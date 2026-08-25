import AudioToolbox
import CoreAudio
import Foundation
import RealtimeState

/// Driverless system-wide attenuation using a Core Audio process tap.
///
/// Architecture and teardown rules are adapted from the MIT-licensed Waves
/// project by Jonathan Reed: https://github.com/JonathanRReed/Waves
final class GlobalTapController {
    struct RenderDiagnostics {
        let renderCount: UInt64
        let inputBufferCount: UInt32
        let outputBufferCount: UInt32
        let inputChannels: UInt32
        let outputChannels: UInt32
        let inputBytes: UInt32
        let outputBytes: UInt32
        let mismatchCount: UInt64
    }

    private var tapID = CoreAudioHelpers.unknown
    private var aggregateID = CoreAudioHelpers.unknown
    private var ioProcID: AudioDeviceIOProcID?
    private var tapDescription: CATapDescription?
    private var format: TapFormat?
    private let callbackQueue = DispatchQueue(label: "master-dial.render", qos: .userInteractive)
    private let state: OpaquePointer

    private(set) var outputName = "AudioBox USB 96"
    private(set) var isRunning = false

    init(initialGain: Float, muted: Bool) {
        guard let state = ABVRealtimeStateCreate(initialGain, muted) else {
            fatalError("Could not allocate real-time volume state")
        }
        self.state = state
    }

    deinit {
        stop()
        ABVRealtimeStateDestroy(state)
    }

    func setControls(gain: Float, muted: Bool) {
        ABVRealtimeStateSetControls(state, min(1, max(0, gain)), muted)
    }

    func start() throws {
        guard #available(macOS 14.2, *) else { throw AudioBoxError.unsupportedOS }
        stop()

        let device = try CoreAudioHelpers.audioBox()
        outputName = device.name

        let description = CATapDescription(
            stereoGlobalTapButExcludeProcesses: CoreAudioHelpers.currentProcessObject()
        )
        description.name = "Master Dial global tap"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        tapDescription = description

        do {
            try CoreAudioHelpers.check(AudioHardwareCreateProcessTap(description, &tapID), "create process tap")
            let tapUID = try CoreAudioHelpers.tapUID(tapID)
            format = try CoreAudioHelpers.tapFormat(tapID)

            let aggregateDescription: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Master Dial private route",
                kAudioAggregateDeviceUIDKey: "app.master-dial.aggregate.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: device.uid,
                kAudioAggregateDeviceClockDeviceKey: device.uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[
                    kAudioSubDeviceUIDKey: device.uid,
                    kAudioSubDeviceDriftCompensationKey: false,
                ]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true,
                ]],
            ]
            try CoreAudioHelpers.check(
                AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregateID),
                "create private aggregate device"
            )

            var proc: AudioDeviceIOProcID?
            let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, callbackQueue) {
                [unowned self] _, inputData, _, outputData, _ in
                self.render(inputData, to: outputData)
            }
            try CoreAudioHelpers.check(status, "create aggregate IOProc")
            guard let proc else { throw AudioBoxError.invalidProperty("IOProc") }
            ioProcID = proc

            // The AudioBox is full-duplex, so the aggregate's input side also
            // contains its microphone/instrument stream. The process tap is
            // appended after the physical subdevice streams; enable only that
            // final input stream. All physical output streams remain enabled.
            try enableStreams(proc, scope: kAudioObjectPropertyScopeInput, onlyLast: true)
            try enableStreams(proc, scope: kAudioObjectPropertyScopeOutput, onlyLast: false)
            try CoreAudioHelpers.check(AudioDeviceStart(aggregateID, proc), "start private aggregate device")
            isRunning = true
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        // Fail open: release the tap's mute before stopping its renderer.
        if let tapDescription, tapID != CoreAudioHelpers.unknown {
            tapDescription.muteBehavior = .unmuted
            var reference: CFTypeRef = tapDescription
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyDescription,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = withUnsafePointer(to: &reference) {
                AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<CFTypeRef>.size), $0)
            }
        }

        if let ioProcID, aggregateID != CoreAudioHelpers.unknown {
            _ = AudioDeviceStop(aggregateID, ioProcID)
            callbackQueue.sync {}
            _ = AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID != CoreAudioHelpers.unknown {
            _ = AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = CoreAudioHelpers.unknown
        }
        if #available(macOS 14.2, *), tapID != CoreAudioHelpers.unknown {
            _ = AudioHardwareDestroyProcessTap(tapID)
            tapID = CoreAudioHelpers.unknown
        }
        tapDescription = nil
        format = nil
        isRunning = false
    }

    func diagnostics() -> RenderDiagnostics {
        var inputBufferCount: UInt32 = 0
        var outputBufferCount: UInt32 = 0
        var inputChannels: UInt32 = 0
        var outputChannels: UInt32 = 0
        var inputBytes: UInt32 = 0
        var outputBytes: UInt32 = 0
        var mismatchCount: UInt64 = 0
        ABVRealtimeStateLoadGeometry(
            state,
            &inputBufferCount,
            &outputBufferCount,
            &inputChannels,
            &outputChannels,
            &inputBytes,
            &outputBytes,
            &mismatchCount
        )
        return RenderDiagnostics(
            renderCount: ABVRealtimeStateLoadRenderCount(state),
            inputBufferCount: inputBufferCount,
            outputBufferCount: outputBufferCount,
            inputChannels: inputChannels,
            outputChannels: outputChannels,
            inputBytes: inputBytes,
            outputBytes: outputBytes,
            mismatchCount: mismatchCount
        )
    }

    private func render(
        _ inputData: UnsafePointer<AudioBufferList>,
        to outputData: UnsafeMutablePointer<AudioBufferList>
    ) {
        ABVRealtimeStateMarkRender(state)
        guard let format else { zero(outputData); return }

        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        let outputs = UnsafeMutableAudioBufferListPointer(outputData)
        let expectedTapBuffers = format.isInterleaved ? 1 : format.channels
        let inputStart = inputs.count - expectedTapBuffers
        let firstInputChannels = inputs.count > 0 ? inputs[max(0, inputStart)].mNumberChannels : 0
        let firstOutputChannels = outputs.count > 0 ? outputs[0].mNumberChannels : 0
        let firstInputBytes = inputs.count > 0 ? inputs[max(0, inputStart)].mDataByteSize : 0
        let firstOutputBytes = outputs.count > 0 ? outputs[0].mDataByteSize : 0

        guard inputStart >= 0, outputs.count > 0 else {
            ABVRealtimeStateStoreGeometry(
                state, UInt32(inputs.count), UInt32(outputs.count), firstInputChannels,
                firstOutputChannels, firstInputBytes, firstOutputBytes, true
            )
            zero(outputData)
            return
        }

        let inputIsInterleaved = expectedTapBuffers == 1
            && inputs[inputStart].mNumberChannels >= 2
        let inputIsPlanar = expectedTapBuffers >= 2
            && inputs[inputStart].mNumberChannels == 1
            && inputs[inputStart + 1].mNumberChannels == 1
        let outputIsInterleaved = outputs.count == 1 && outputs[0].mNumberChannels >= 2
        let outputIsPlanar = outputs.count >= 2
            && outputs[0].mNumberChannels == 1
            && outputs[1].mNumberChannels == 1

        guard (inputIsInterleaved || inputIsPlanar),
              (outputIsInterleaved || outputIsPlanar) else {
            ABVRealtimeStateStoreGeometry(
                state, UInt32(inputs.count), UInt32(outputs.count), firstInputChannels,
                firstOutputChannels, firstInputBytes, firstOutputBytes, true
            )
            zero(outputData)
            return
        }

        let inputFrames: Int
        if inputIsInterleaved {
            let buffer = inputs[inputStart]
            inputFrames = Int(buffer.mDataByteSize) /
                (MemoryLayout<Float>.size * Int(buffer.mNumberChannels))
        } else {
            inputFrames = min(
                Int(inputs[inputStart].mDataByteSize),
                Int(inputs[inputStart + 1].mDataByteSize)
            ) / MemoryLayout<Float>.size
        }

        let outputFrames: Int
        if outputIsInterleaved {
            let buffer = outputs[0]
            outputFrames = Int(buffer.mDataByteSize) /
                (MemoryLayout<Float>.size * Int(buffer.mNumberChannels))
        } else {
            outputFrames = min(Int(outputs[0].mDataByteSize), Int(outputs[1].mDataByteSize)) /
                MemoryLayout<Float>.size
        }

        let frameCount = min(inputFrames, outputFrames)
        guard frameCount > 0 else {
            ABVRealtimeStateStoreGeometry(
                state, UInt32(inputs.count), UInt32(outputs.count), firstInputChannels,
                firstOutputChannels, firstInputBytes, firstOutputBytes, true
            )
            zero(outputData)
            return
        }

        let target = ABVRealtimeStateLoadMuted(state) ? Float(0) : ABVRealtimeStateLoadTargetGain(state)
        var current = ABVRealtimeStateLoadCurrentGain(state)
        let rampFrames = max(1, min(frameCount, Int(format.sampleRate * 0.015)))
        let increment = (target - current) / Float(rampFrames)

        guard let input0 = inputs[inputStart].mData?.assumingMemoryBound(to: Float.self),
              let output0 = outputs[0].mData?.assumingMemoryBound(to: Float.self) else {
            ABVRealtimeStateStoreGeometry(
                state, UInt32(inputs.count), UInt32(outputs.count), firstInputChannels,
                firstOutputChannels, firstInputBytes, firstOutputBytes, true
            )
            zero(outputData)
            return
        }
        let input1 = inputIsPlanar
            ? inputs[inputStart + 1].mData?.assumingMemoryBound(to: Float.self)
            : nil
        let output1 = outputIsPlanar
            ? outputs[1].mData?.assumingMemoryBound(to: Float.self)
            : nil
        guard !inputIsPlanar || input1 != nil, !outputIsPlanar || output1 != nil else {
            zero(outputData)
            return
        }

        zero(outputData)
        let inputChannels = Int(inputs[inputStart].mNumberChannels)
        let outputChannels = Int(outputs[0].mNumberChannels)
        for frame in 0..<frameCount {
            if frame < rampFrames { current += increment }
            let left: Float
            let right: Float
            if inputIsInterleaved {
                left = input0[frame * inputChannels]
                right = input0[frame * inputChannels + 1]
            } else {
                left = input0[frame]
                right = input1![frame]
            }

            if outputIsInterleaved {
                output0[frame * outputChannels] = left * current
                output0[frame * outputChannels + 1] = right * current
            } else {
                output0[frame] = left * current
                output1![frame] = right * current
            }
        }

        ABVRealtimeStateStoreCurrentGain(state, current)
        ABVRealtimeStateStoreGeometry(
            state, UInt32(inputs.count), UInt32(outputs.count), firstInputChannels,
            firstOutputChannels, firstInputBytes, firstOutputBytes, false
        )
    }

    private func zero(_ outputData: UnsafeMutablePointer<AudioBufferList>) {
        for buffer in UnsafeMutableAudioBufferListPointer(outputData) {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
    }

    private func enableStreams(
        _ proc: AudioDeviceIOProcID,
        scope: AudioObjectPropertyScope,
        onlyLast: Bool
    ) throws {
        var configAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        try CoreAudioHelpers.check(AudioObjectGetPropertyDataSize(aggregateID, &configAddress, 0, nil, &size), "read aggregate streams")
        let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        try CoreAudioHelpers.check(AudioObjectGetPropertyData(aggregateID, &configAddress, 0, nil, &size, storage), "read aggregate stream configuration")
        let streamCount = storage.assumingMemoryBound(to: AudioBufferList.self).pointee.mNumberBuffers
        guard streamCount > 0 else { return }

        let usageSize = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + (Int(streamCount) - 1) * MemoryLayout<UInt32>.size
        let usage = UnsafeMutableRawPointer.allocate(byteCount: usageSize, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { usage.deallocate() }
        usage.initializeMemory(as: UInt8.self, repeating: 0, count: usageSize)
        let typed = usage.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        typed.pointee.mIOProc = unsafeBitCast(proc, to: UnsafeMutableRawPointer.self)
        typed.pointee.mNumberStreams = streamCount
        let offset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) ?? 0
        let flags = usage.advanced(by: offset).assumingMemoryBound(to: UInt32.self)
        for index in 0..<Int(streamCount) {
            flags[index] = onlyLast ? (index == Int(streamCount) - 1 ? 1 : 0) : 1
        }

        var usageAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        try CoreAudioHelpers.check(
            AudioObjectSetPropertyData(aggregateID, &usageAddress, 0, nil, UInt32(usageSize), usage),
            "enable aggregate streams"
        )
    }
}
