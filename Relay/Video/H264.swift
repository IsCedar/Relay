import CoreMedia
import Foundation

struct H264 {
    private var format: CMVideoFormatDescription?
    private static let invalid = Bridge.Failure(String(localized: "Couldn't decode the H.264 video from the phone."))

    // Android uses Annex B start codes. Core Media expects length-prefixed NAL units.
    static func units(_ data: Data) -> [Data] {
        var result: [Data] = []
        let prefix = Data([0, 0, 1])
        var cursor = data.startIndex
        while let marker = data.range(of: prefix, in: cursor..<data.endIndex) {
            var end = marker.lowerBound
            if end > cursor && data[end - 1] == 0 { end -= 1 }
            if cursor > data.startIndex && end > cursor { result.append(data[cursor..<end]) }
            cursor = marker.upperBound
        }
        if cursor > data.startIndex && cursor < data.endIndex { result.append(data[cursor...]) }
        return result
    }

    mutating func configure(_ data: Data) throws {
        let units = Self.units(data)
        guard let sps = units.first(where: { $0.first! & 31 == 7 }),
              let pps = units.first(where: { $0.first! & 31 == 8 }) else { throw Self.invalid }
        let status = sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2,
                    parameterSetPointers: [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!],
                    parameterSetSizes: [s.count, p.count], nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
        }
        guard status == noErr else { throw Self.invalid }
    }

    func sample(_ data: Data) throws -> CMSampleBuffer {
        guard let format else { throw Self.invalid }
        var bytes = Data()
        for unit in Self.units(data) {
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
            bytes.append(unit)
        }
        var block: CMBlockBuffer?
        guard !bytes.isEmpty, CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0,
            blockBufferOut: &block) == noErr, let block else { throw Self.invalid }
        let status = bytes.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: $0.count)
        }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        guard status == noErr, CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: [bytes.count], sampleBufferOut: &sample
        ) == noErr, let sample else { throw Self.invalid }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
              let first = attachments.first else { throw Self.invalid }
        first[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }
}
