// The three tag readers the S0.5 spike compares: AVFoundation, AudioToolbox and our own parsers
// (SonanceCore/Tags). Apple-only. None of them returns anything but a `TagSet` plus key names and short
// notes; nothing here prints or logs a tag value.

import AVFoundation
import AudioToolbox
import Foundation
import SonanceCore

public enum SystemTagReader {
    /// Largest piece of metadata our reader loads in one go (`ParserLimits.maxElementBytes`, 64 MiB).
    public static let ownReadCap: Int = ParserLimits.maxElementBytes

    // MARK: AVFoundation

    /// Tags as AVFoundation exposes them: the unified `metadata` plus every available format
    /// (`availableMetadataFormats` + `loadMetadata(for:)`). Item values are copied inside this function
    /// (`AVMetadataItem` is not Sendable).
    @concurrent public static func avFoundation(_ url: URL) async -> TagReadResult {
        var result = TagReadResult()
        let asset = AVURLAsset(url: url)
        var infos: [MetadataItemInfo] = []

        // Format-specific lists first (their keys are the precise ones), the unified list second.
        do {
            let formats: [AVMetadataFormat] = try await asset.load(.availableMetadataFormats)
            result.opened = true
            result.diagnostics.append("formati: " + formats.map { $0.rawValue }.joined(separator: ","))
            for format in formats {
                do {
                    let items: [AVMetadataItem] = try await asset.loadMetadata(for: format)
                    result.diagnostics.append("\(format.rawValue): \(items.count) voci")
                    for item in items {
                        let info: MetadataItemInfo = await readInfo(item)
                        infos.append(info)
                    }
                } catch {
                    result.diagnostics.append("\(format.rawValue): errore \(errorCode(error))")
                }
            }
        } catch {
            result.diagnostics.append("formati: errore \(errorCode(error))")
        }

        do {
            let items: [AVMetadataItem] = try await asset.load(.metadata)
            result.opened = true
            result.diagnostics.append("metadata: \(items.count) voci")
            for item in items {
                let info: MetadataItemInfo = await readInfo(item)
                infos.append(info)
            }
        } catch {
            result.diagnostics.append("metadata: errore \(errorCode(error))")
        }

        var tags = TagSet()
        var seen: Set<String> = []
        for info in infos {
            AVTagMapper.apply(info, to: &tags)
            let name: String = AVTagMapper.keyName(info)
            if !seen.contains(name) {
                seen.insert(name)
                result.keysSeen.append(name)
            }
        }
        result.tags = tags
        return result
    }

    private static func readInfo(_ item: AVMetadataItem) async -> MetadataItemInfo {
        var info = MetadataItemInfo()
        info.identifier = item.identifier?.rawValue
        info.keySpace = item.keySpace?.rawValue
        info.key = keyText(item.key)
        info.commonKey = item.commonKey?.rawValue
        // The synchronous `extraAttributes` is the only accessor with a plain (non-Sendable) dictionary;
        // it is read once here and reduced to strings.
        if let attributes = item.extraAttributes {
            for (attributeKey, attributeValue) in attributes {
                info.attributeKeys.append(attributeKey.rawValue)
                if let text = attributeValue as? String { info.attributeStrings.append(text) }
            }
        }
        let text: String? = try? await item.load(.stringValue)
        info.stringValue = text
        let number: NSNumber? = try? await item.load(.numberValue)
        info.numberValue = number?.intValue
        let data: Data? = try? await item.load(.dataValue)
        if let data = data { info.dataValue = [UInt8](data) }
        return info
    }

    /// ID3 keys are strings ("TIT2"); iTunes keys may be numeric FourCCs, turned into four Latin-1 characters.
    private static func keyText(_ key: (any NSCopying & NSObjectProtocol)?) -> String? {
        guard let key = key else { return nil }
        if let text = key as? String { return text }
        if let number = key as? NSNumber {
            let value: UInt32 = number.uint32Value
            var text = ""
            let shifts: [UInt32] = [24, 16, 8, 0]
            for shift in shifts {
                let byte: UInt8 = UInt8(truncatingIfNeeded: value >> shift)
                text.unicodeScalars.append(Unicode.Scalar(byte))
            }
            return text
        }
        return nil
    }

    private static func errorCode(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)#\(nsError.code)"
    }

    // MARK: AudioToolbox

    /// FourCC 'aart': `kAudioFilePropertyAlbumArtwork`. Written as a number because the Swift symbol's
    /// availability on iOS is not verified (no local compiler); an unknown property just returns an error
    /// status, which is itself the measurement.
    static let albumArtworkProperty: AudioFilePropertyID = 0x6161_7274

    /// Tags as `AudioFile` exposes them: the info dictionary (title, artist, album, year, genre, track
    /// number, ...) and the album artwork property. The info dictionary has no keys for album artist
    /// (only when the container maps it), ReplayGain or iTunNORM, so those stay empty unless a key shows up.
    public static func audioToolbox(_ url: URL) -> TagReadResult {
        var result = TagReadResult()
        var fileID: AudioFileID?
        let openStatus: OSStatus = AudioFileOpenURL(url as CFURL, .readPermission, 0, &fileID)
        guard openStatus == noErr, let file = fileID else {
            result.diagnostics.append("AudioFileOpenURL stato \(openStatus)")
            return result
        }
        defer { _ = AudioFileClose(file) }
        result.opened = true

        var dictionary: Unmanaged<CFDictionary>?
        var dictionarySize: UInt32 = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        let infoStatus: OSStatus = AudioFileGetProperty(
            file, kAudioFilePropertyInfoDictionary, &dictionarySize, &dictionary)
        if infoStatus == noErr, let dictionary = dictionary {
            let info: NSDictionary = dictionary.takeRetainedValue() as NSDictionary
            result.diagnostics.append("info dictionary: \(info.count) chiavi")
            var tags = TagSet()
            for (rawKey, rawValue) in info {
                guard let key = rawKey as? String else { continue }
                result.keysSeen.append("info/" + key)
                let text: String? = (rawValue as? String) ?? (rawValue as? NSNumber).map { String($0.intValue) }
                guard let value = text else { continue }
                var infoItem = MetadataItemInfo()
                infoItem.key = key
                infoItem.stringValue = value
                AVTagMapper.apply(infoItem, to: &tags)
            }
            result.tags = tags
        } else {
            result.diagnostics.append("info dictionary stato \(infoStatus)")
        }

        // Album artwork (macOS header: CFDataRef, may not exist or be empty on iOS).
        var artworkSize: UInt32 = 0
        var writable: UInt32 = 0
        let artworkInfoStatus: OSStatus = AudioFileGetPropertyInfo(file, albumArtworkProperty, &artworkSize, &writable)
        if artworkInfoStatus == noErr, artworkSize > 0 {
            var artwork: Unmanaged<CFData>?
            var size: UInt32 = UInt32(MemoryLayout<Unmanaged<CFData>?>.size)
            let status: OSStatus = AudioFileGetProperty(file, albumArtworkProperty, &size, &artwork)
            if status == noErr, let artwork = artwork {
                let data: Data = artwork.takeRetainedValue() as Data
                if !data.isEmpty {
                    let bytes: [UInt8] = [UInt8](data)
                    result.tags.artwork = TagArtwork(
                        bytes: bytes, mimeType: AVTagMapper.imageMimeType(bytes), pictureType: nil)
                }
            } else {
                result.diagnostics.append("artwork lettura stato \(status)")
            }
        } else {
            result.diagnostics.append("artwork stato \(artworkInfoStatus) (non esposto)")
        }
        return result
    }

    // MARK: Own parsers

    /// Our parsers, chosen by the magic bytes and never by the extension (see `OwnTagFileReader`): ID3v2
    /// (+ "fLaC" after the tag = FLAC), "fLaC", "RIFF"/"WAVE", an "ftyp" box at offset 4; a bare MPEG
    /// frame sync is MPEG audio without a leading ID3v2 tag. The file is read by seeking, never whole.
    public static func own(_ url: URL) -> TagReadResult {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let source: TagByteSource = try TagByteSource.file(handle)
            return OwnTagFileReader.read(source)
        } catch {
            var result = TagReadResult()
            result.diagnostics.append("lettura file errore \(errorCode(error))")
            return result
        }
    }

    /// The dispatch of `own`, on bytes already in memory (tests, fuzzing).
    static func parseOwn(bytes: [UInt8], into result: inout TagReadResult) {
        result = OwnTagFileReader.read(TagByteSource.memory(bytes))
    }
}
