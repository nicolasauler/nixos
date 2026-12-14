"""Move p3 into p2 in both GPTs, retaining every UUID, size and valid CRC."""

import os
import struct
import zlib


# sgdisk won't create overlapping partitions. Patch the disposable VM disk
# directly so the kernel, sfdisk and lsblk all see the same malformed layout.
with open('/dev/vdb', 'r+b', buffering=0) as disk:
    end = disk.seek(0, os.SEEK_END)
    for position in (512, end - 512):
        disk.seek(position)
        header = bytearray(disk.read(512))
        table_sector, entries, stride = struct.unpack_from('<QII', header, 72)
        disk.seek(table_sector * 512)
        table = bytearray(disk.read(entries * stride))
        start, last = struct.unpack_from('<QQ', table, 2 * stride + 32)
        struct.pack_into('<QQ', table, 2 * stride + 32, start - 2048, last - 2048)
        struct.pack_into('<I', header, 88, zlib.crc32(table))
        struct.pack_into('<I', header, 16, 0)
        size, = struct.unpack_from('<I', header, 12)
        struct.pack_into('<I', header, 16, zlib.crc32(header[:size]))
        disk.seek(table_sector * 512)
        disk.write(table)
        disk.seek(position)
        disk.write(header)
    os.fsync(disk.fileno())
