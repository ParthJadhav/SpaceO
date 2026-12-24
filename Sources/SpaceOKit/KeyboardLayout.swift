import Carbon.HIToolbox
import Foundation

/// Reads which character a key types. A native app interprets a key code through the active
/// keyboard layout, so US key positions alone cannot rule out a clipboard shortcut.
enum KeyboardLayout {
    /// The character `combo` types with Command held in the active layout, or nil when unknown.
    static func activeCharacter(for combo: KeyCombo) -> String? {
        // Text Input Sources belongs to the main thread; the daemon serves keys on other threads.
        guard Thread.isMainThread else {
            return DispatchQueue.main.sync { activeCharacter(for: combo) }
        }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return nil
        }
        return character(for: combo, in: source)
    }

    static func character(for combo: KeyCombo, in source: TISInputSource) -> String? {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        // Command counts because some layouts switch to QWERTY while it is held. Option and
        // Control do not: they change the character, but an app still matches the plain letter.
        let modifiers = cmdKey | (combo.flags.contains(.maskShift) ? shiftKey : 0)
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = layout.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(
                base.assumingMemoryBound(to: UCKeyboardLayout.self), combo.keyCode,
                UInt16(kUCKeyActionDown), UInt32(modifiers >> 8), UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
                characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
