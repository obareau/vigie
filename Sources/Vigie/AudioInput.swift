import AudioToolbox
import CoreAudio
import Foundation
import VInputC

struct VigieError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw VigieError("\(what) : erreur Core Audio \(status)") }
}

/// Ouvre un périphérique en entrée par l'AUHAL : tous ses canaux, en float32
/// non entrelacé, à sa fréquence native. Le fil temps réel est en C (VInputC).
final class AudioInput {
    private(set) var unit: AudioUnit?
    private(set) var ctx: OpaquePointer?
    private(set) var channels = 0
    private(set) var sampleRate: Double = 0

    /// Secondes d'audio que le tampon circulaire peut retenir avant de perdre.
    static let ringSeconds = 10.0

    func start(deviceID: AudioDeviceID) throws {
        stop()
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                             componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else { throw VigieError("AUHAL introuvable") }
        var made: AudioUnit?
        try check(AudioComponentInstanceNew(comp, &made), "création de l'unité d'entrée")
        guard let au = made else { throw VigieError("unité d'entrée absente") }
        unit = au

        do {
            var one: UInt32 = 1, zero: UInt32 = 0
            let u32 = UInt32(MemoryLayout<UInt32>.size)
            try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, u32), "activation de l'entrée")
            try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &zero, u32), "coupure de la sortie")
            var dev = deviceID
            try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                           &dev, UInt32(MemoryLayout<AudioDeviceID>.size)), "choix du périphérique")

            var hw = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hw, &size), "lecture du format")
            let ch = hw.mChannelsPerFrame
            guard ch > 0, hw.mSampleRate > 0 else { throw VigieError("ce périphérique n'a pas d'entrée utilisable") }

            var client = AudioStreamBasicDescription(
                mSampleRate: hw.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                mChannelsPerFrame: ch, mBitsPerChannel: 32, mReserved: 0)
            try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size), "format de travail")

            var maxFrames: UInt32 = 0
            size = u32
            AudioUnitGetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, &size)
            maxFrames = max(maxFrames, 4096)

            guard let c = vinput_create(au, ch, maxFrames, UInt32(hw.mSampleRate * Self.ringSeconds)) else {
                throw VigieError("mémoire insuffisante pour \(ch) canaux")
            }
            ctx = c
            channels = Int(ch)
            sampleRate = hw.mSampleRate
            try check(vinput_install(c), "rappel d'entrée")
            try check(AudioUnitInitialize(au), "initialisation")
            try check(AudioOutputUnitStart(au), "démarrage")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let au = unit {
            AudioOutputUnitStop(au)
            AudioUnitUninitialize(au)
            AudioComponentInstanceDispose(au)
        }
        unit = nil
        if let c = ctx { vinput_destroy(c) }
        ctx = nil
        channels = 0
    }
}
