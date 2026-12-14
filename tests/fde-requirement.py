"""Add an unknown mandatory requirement to both copies of a guest LUKS2 header."""

import hashlib
import json


# Keep the live mapping, UUID and key material intact. The LUKS2 checksum
# covers the binary header (checksum zeroed) and the entire padded JSON area.
with open('/run/unsupported', 'r+b') as backup:
    size = 16 * 1024
    for offset, magic in [(0, b'LUKS'), (size, b'SKUL')]:
        backup.seek(offset)
        header = bytearray(backup.read(size))
        assert header[:4] == magic and int.from_bytes(header[8:16], 'big') == size
        assert header[72:79] == b'sha256\0'
        data = json.loads(header[4096:].rstrip(b'\0'))
        data['config']['requirements'] = {'mandatory': ['unknown-requirement']}
        encoded = json.dumps(data, separators=(',', ':')).encode()
        assert len(encoded) < size - 4096
        header[4096:] = encoded.ljust(size - 4096, b'\0')
        header[448:512] = bytes(64)
        header[448:480] = hashlib.sha256(header).digest()
        backup.seek(offset)
        backup.write(header)
