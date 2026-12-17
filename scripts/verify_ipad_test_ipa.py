#!/usr/bin/env python3
"""Verify the actual legacy test IPA, including its embedded XML entitlements."""
import plistlib
import struct
import sys
import zipfile

BUNDLE = "com.hadashboard.ipadtest"

def verify(path):
    with zipfile.ZipFile(path) as archive:
        plists = [name for name in archive.namelist()
                  if name.startswith("Payload/") and name.count("/") == 2
                  and name.endswith(".app/Info.plist")]
        assert len(plists) == 1, "Expected exactly one app bundle"
        name = plists[0]
        root = name.rsplit("/", 1)[0]
        info = plistlib.loads(archive.read(name))
        assert info["CFBundleIdentifier"] == BUNDLE
        assert info["CFBundleVersion"] == "355"
        assert info["MinimumOSVersion"] == "9.0"
        assert root + "/embedded.mobileprovision" not in archive.namelist()
        binary = archive.read(root + "/" + info["CFBundleExecutable"])
        assert binary[:4] == b"\xcf\xfa\xed\xfe", "Expected thin 64-bit Mach-O"
        assert struct.unpack_from("<I", binary, 4)[0] == 0x0100000C, "Expected arm64"
        ncmds, sizeofcmds = struct.unpack_from("<II", binary, 16)
        offset = 32
        signatures = []
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", binary, offset)
            assert size >= 8 and offset + size <= 32 + sizeofcmds
            if cmd == 0x1D:
                start, length = struct.unpack_from("<II", binary, offset + 8)
                assert start + length <= len(binary)
                signatures.append(binary[start:start + length])
            offset += size
        assert len(signatures) == 1
        sig = signatures[0]
        magic, length, count = struct.unpack_from(">III", sig)
        assert magic == 0xFADE0CC0 and length <= len(sig)
        assert 12 + count * 8 <= length
        slots = {}
        for i in range(count):
            slot, start = struct.unpack_from(">II", sig, 12 + i * 8)
            assert start + 8 <= length and slot not in slots
            magic, size = struct.unpack_from(">II", sig, start)
            assert size >= 8 and start + size <= length
            slots[slot] = (magic, sig[start + 8:start + size])
        assert 5 in slots, "Missing XML entitlements (required for legacy iOS)"
        magic, xml = slots[5]
        assert magic == 0xFADE7171
        assert plistlib.loads(xml) == {"application-identifier": BUNDLE}, "Unexpected entitlement(s)"
        # CodeDirectory flags: ad-hoc, not a borrowed developer signature.
        assert 0 in slots
        assert struct.unpack_from(">I", slots[0][1], 4)[0] & 2
        print("Verified: Build 355, arm64, iOS 9.0+, ad-hoc, isolated XML application-identifier only.")

if __name__ == "__main__":
    verify(sys.argv[1])
