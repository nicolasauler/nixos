"""Shared disk checks and transitions for the three offline rescue commands."""

import argparse
import base64
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid


MIB = 1024 * 1024
SHIFT = 16 * MIB
CIPHER = 'aes-xts-plain64'
IMAGES = ('gpt.bin', 'esp.img', 'root.partclone')


def step(*parts):
    # A pipeline can keep running after tee has lost its log. Finish the log
    # write synchronously *before* dispatching each command instead.
    with (Path(sys.argv[2]) / 'steps.log').open('a') as stream:
        print(*parts, file=stream)
    print(*parts)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def output(*command):
    return subprocess.check_output(command, text=True).strip()


def run(*command):
    step('+', *command)
    subprocess.run(command, check=True)


def arguments(action):
    parser = argparse.ArgumentParser(prog=f'fde-{action}', allow_abbrev=False)
    parser.add_argument('--disk', default='/dev/nvme0n1')
    parser.add_argument('--disk-uuid', default='b6d5e266-808c-4c90-875d-fffc9bc3f784')
    parser.add_argument('--disk-bytes', type=int, default=1024209543168)
    parser.add_argument('--esp-partuuid', default='a43b1fa3-debf-4838-9b2d-bc28bfa68cd3')
    parser.add_argument('--esp-bytes', type=int, default=1073741824)
    parser.add_argument('--esp-start', type=int, default=4096, help='first 512-byte sector')
    parser.add_argument('--root-partuuid', default='28407dda-619e-4aa0-9a0b-388725f551b8')
    parser.add_argument('--root-bytes', type=int, default=949595267072)
    parser.add_argument('--root-start', type=int, default=2101248, help='first 512-byte sector')
    parser.add_argument('--fs-uuid', default='06da8b1e-1b74-4799-ad55-24490428df54')
    parser.add_argument('--swap-partuuid', default='528e1e72-aae8-4bc5-abea-199bf58318f5')
    parser.add_argument('--swap-bytes', type=int, default=73532500480)
    parser.add_argument('--swap-start', type=int, default=1856779504, help='first 512-byte sector')
    if action != 'encrypt':
        parser.add_argument('mount', type=Path, help='mount point of the unlocked LUKS backup drive')
    if action == 'backup':
        parser.add_argument('--verify', action='store_true', help='only verify an existing backup')
    if action == 'restore':
        parser.add_argument('--confirm-plaintext', action='store_true', required=True,
                            help='overwrite the original disk and return it to plaintext')
    return parser.parse_args(sys.argv[3:])


def table(disk):
    gpt = json.loads(output('sfdisk', '--json', disk))['partitiontable']
    require(gpt['label'] == 'gpt' and gpt['sectorsize'] == 512, 'expected a GPT with 512-byte sectors')
    # sfdisk also reads the staged partition table from a sparse file. Its
    # device name will differ. Compare all the on-disk fields, not the paths.
    del gpt['device']
    for part in gpt['partitions']:
        del part['node']
    return gpt


def idle(device):
    path = Path(device)
    require(path.is_block_device(), f'{device} is not a block device')
    holders = Path('/sys/class/block') / path.name / 'holders'
    require(not any(holders.iterdir()), f'{device} has a holder')
    mounted = output('findmnt', '-rn', '-o', 'MAJ:MIN').splitlines()
    require(output('lsblk', '-dnro', 'MAJ:MIN', device) not in mounted, f'{device} is mounted')
    for active in output('swapon', '--show=NAME', '--raw', '--noheadings').splitlines():
        require(not path.samefile(active), f'{device} is active swap')
    # The kernel can see exclusive users outside our mount namespace too.
    os.close(os.open(device, os.O_RDONLY | os.O_EXCL))


def check_swap(device, partuuid):
    # blkdiscard's interactive signature check isn't a guard for piped input.
    # The raw backing partition for per-boot encrypted swap has no signature.
    idle(device)
    signatures = output('wipefs', '--noheadings', '--output', 'TYPE', device)
    require(not signatures, f'unexpected signature on old swap {device}: {signatures}')
    # wipefs can also print nothing on I/O error. Demand successful probing
    # of this GPT entry, not just the absence of recognized signatures.
    fields = dict(line.split('=', 1) for line in output('blkid', '-p', '-o', 'export', device).splitlines())
    require(fields.get('PART_ENTRY_UUID') == partuuid and 'TYPE' not in fields and 'PTTYPE' not in fields,
            f'expected unsigned swap partition {partuuid} on {device}')


def require_free_mapping(mapping):
    require(not os.path.lexists(mapping) and not any(
        name.read_text().strip() == mapping.name for name in Path('/sys/class/block').glob('dm-*/dm/name')
    ), f'{mapping} already exists')


def preflight(args):
    step('Checking disk, GPT, kernel partition geometry, mounts, swap and holders.')
    run('udevadm', 'settle')
    disk = args.disk
    require(str(Path(disk).resolve(strict=True)) == disk, 'use the canonical disk path')
    require(output('lsblk', '-bdnro', 'TYPE,SIZE', disk) == f'disk {args.disk_bytes}',
            f'expected a {args.disk_bytes}-byte disk at {disk}')
    idle(disk)
    gpt = table(disk)
    require(gpt['id'].lower() == args.disk_uuid and len(gpt['partitions']) == 3, 'wrong GPT identity or partition count')
    expected = [
        (args.esp_partuuid, args.esp_bytes, 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'),
        (args.root_partuuid, args.root_bytes, '0fc63daf-8483-4772-8e79-3d69d8477de4'),
        (args.swap_partuuid, args.swap_bytes, '0657fd6d-a4ab-43c4-84e5-0933c84b4f4f'),
    ]
    devices = []
    starts = [args.esp_start, args.root_start, args.swap_start]
    end = gpt['firstlba']
    limit = gpt['lastlba'] + 1
    require(34 <= end < limit <= args.disk_bytes // 512 - 33, 'invalid usable GPT range')
    for number, (partuuid, size, kind) in enumerate(expected, 1):
        device = disk + ('p' if disk[-1].isdigit() else '') + str(number)
        part = gpt['partitions'][number - 1]
        start = part['start']
        require(end <= start < start + part['size'] <= limit, f'overlap or out-of-range partition: {device}')
        require(start == starts[number - 1], f'unexpected first sector {start} for {device}')
        end = start + part['size']
        require(part['uuid'].lower() == partuuid and part['size'] * 512 == size and part['type'].lower() == kind,
                f'wrong GPT entry for {device}: expected {partuuid}, {size} bytes, type {kind}')
        kernel = output('lsblk', '-bdnro', 'TYPE,PKNAME,START,SIZE,PARTUUID', device)
        require(kernel == f"part {Path(disk).name} {part['start']} {size} {partuuid}", f'unexpected kernel device: {kernel}')
        if number == 3:
            check_swap(device, partuuid)
        else:
            idle(device)
        devices.append(device)
    require_free_mapping(Path('/dev/mapper/root'))
    return gpt, devices


def probe(device, field):
    # Don't trust the udev cache after changes by resize2fs or cryptsetup.
    return output('blkid', '-p', '-s', field, '-o', 'value', device)


def filesystem(device, args):
    require(probe(device, 'TYPE') == 'ext4' and probe(device, 'UUID') == args.fs_uuid,
            f'expected ext4 UUID {args.fs_uuid} on {device}')
    fields = {}
    for line in output('tune2fs', '-l', device).splitlines():
        key, _, value = line.partition(':')
        fields[key] = value.strip()
    block = int(fields['Block size'])
    size = int(fields['Block count']) * block
    used = size - int(fields['Free blocks']) * block
    clean = fields['Filesystem state'] == 'clean' and 'needs_recovery' not in fields['Filesystem features'].split()
    step(f'{device}: ext4 {size} bytes, {used} allocated, clean={clean}')
    return size, used, clean


@contextmanager
def backup_file(name):
    # A bind mount can hide a missing or damaged copy until the next boot.
    # Check the descriptor we read, without following links or waiting on FIFOs.
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as stream:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_dev == os.stat('.').st_dev,
                f'expected a regular file on the backup filesystem: {name}')
        yield stream, info.st_size


def manifest(args, gpt):
    result = {'disk_bytes': args.disk_bytes, 'gpt': gpt, 'fs_uuid': args.fs_uuid, 'images': {}}
    for image in IMAGES:
        step(f'Checking {image}')
        with backup_file(image) as (stream, size):
            if image == 'esp.img':
                require(size == args.esp_bytes, 'wrong ESP image size')
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        result['images'][image] = {'bytes': size, 'sha256': digest}
    return result


def check_directory(number):
    actual = os.stat('.').st_dev
    require(f'{os.major(actual)}:{os.minor(actual)}' == number,
            f'backup mount identity mismatch: expected {number}, got {os.major(actual)}:{os.minor(actual)}')


def backup_mount(mount):
    # A mount can still be listed after its parent was overmounted. Pin
    # the actual directory and use relative paths from here on.
    os.chdir(mount)
    number, filesystem_type = output('findmnt', '-nro', 'MAJ:MIN,FSTYPE', '--mountpoint', mount).split()
    check_directory(number)
    require(filesystem_type == 'ext4', f'backup requires ext4, found {filesystem_type}')
    device = (Path('/sys/dev/block') / number).resolve(strict=True)
    mapping_uuid = (device / 'dm/uuid').read_text().strip()
    require(mapping_uuid.startswith('CRYPT-LUKS'), 'mount the unlocked LUKS backup filesystem here first')
    # An unfinished LUKS conversion can expose plaintext through linear
    # targets. Check the live table, not just the UUID. Never use --showkeys.
    targets = output('dmsetup', 'table', f'/dev/{device.name}').splitlines()
    sectors = (device / 'size').read_text().strip()
    require(len(targets) == 1 and targets[0].split()[:4] == ['0', sectors, 'crypt', CIPHER],
            f'backup needs one full-length {CIPHER} target; do not use an unfinished conversion')
    # A pending key rotation can have exactly that table. cryptsetup status
    # checks the backing header against the live UUID; unidentified is n/a.
    name = (device / 'dm/name').read_text().strip()
    status = output('cryptsetup', 'status', name)
    fields = {key.strip(): value.strip() for key, _, value in
              (line.partition(':') for line in status.splitlines()[1:])}
    require(fields.get('type') in ('LUKS1', 'LUKS2') and fields.get('cipher') == CIPHER and fields.get('device'),
            'cannot identify matching LUKS backup metadata')
    require('reencryption' not in fields, 'backup drive has unfinished reencryption')
    backing = fields['device']
    header_uuid = uuid.UUID(output('cryptsetup', 'luksUUID', backing))
    require(mapping_uuid == f"CRYPT-{fields['type']}-{header_uuid.hex}-{name}", 'backup LUKS UUID mismatch')
    if fields['type'] == 'LUKS2':
        # status also omits reencryption for INVALID (e.g. unknown requirements).
        dump = json.loads(output('cryptsetup', 'luksDump', '--dump-json-metadata', backing))
        mandatory = dump['config'].get('requirements', {}).get('mandatory', [])
        require(mandatory == [], f'backup drive has mandatory LUKS2 requirements: {mandatory}')
        require(all(slot['type'] != 'reencrypt' for slot in dump['keyslots'].values()),
                'backup drive has a reencryption keyslot')
        segments = list(dump['segments'].values())
        require(len(segments) == 1 and segments[0]['type'] == 'crypt' and segments[0]['encryption'] == CIPHER,
                f'backup needs a single {CIPHER} LUKS2 segment')

    # Even ext4 can send file data outside dm-crypt via an external journal.
    header = output('dumpe2fs', '-h', f'/dev/{device.name}')
    journal = {key: value.strip() for key, _, value in (line.partition(':') for line in header.splitlines())}
    require('has_journal' in journal['Filesystem features'].split() and int(journal.get('Journal inode', '0')) > 0
            and 'Journal device' not in journal and 'Journal UUID' not in journal,
            'backup requires an internal ext4 journal on the encrypted mapping')
    return number


def images(action, args, gpt, devices, work):
    esp, root, _ = devices
    number = backup_mount(args.mount.absolute())
    directory = Path('fde-backup')
    create = action == 'backup' and not args.verify
    if create:
        require(probe(esp, 'TYPE') == 'vfat', 'expected a FAT ESP')
        size, used, clean = filesystem(root, args)
        require(clean and size == args.root_bytes, 'backup needs the clean original full-size ext4 filesystem')
        # Allow for the block bitmap, checksums, filesystem overhead and the GPT.
        needed = args.esp_bytes + used + size // 100 + 16 * MIB
        available = shutil.disk_usage('.').free
        require(available >= needed, f'backup needs {needed} bytes; only {available} available')
        # A clean flag and a valid partclone CRC cannot detect referenced
        # blocks missing from the allocation bitmap.
        run('e2fsck', '-fn', root)
        directory.mkdir(mode=0o700)
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fchdir(fd)
    finally:
        os.close(fd)
    check_directory(number)
    if create:
        run('sgdisk', '--backup=gpt.bin', args.disk)
        run('dd', f'if={esp}', 'of=esp.img', 'bs=4M', 'conv=fsync', 'status=progress')
        run('cmp', 'esp.img', esp)
        run('partclone.ext4', '-c', '-s', root, '-o', 'root.partclone', '-L', work / 'clone.log')
        with open('manifest.json', 'x') as stream:
            json.dump(manifest(args, gpt), stream, indent=2)
        run('sync', '-f', '.')

    with backup_file('manifest.json') as (stream, _):
        require(json.load(stream) == manifest(args, gpt), 'backup manifest mismatch')
    run('partclone.chkimg', '-s', 'root.partclone', '-L', work / 'check.log')
    # Prove what sgdisk will write before it gets anywhere near the disk.
    with tempfile.NamedTemporaryFile(dir=work) as staged:
        staged.truncate(args.disk_bytes)
        run('sgdisk', '--load-backup=gpt.bin', staged.name)
        require(table(staged.name) == gpt, 'backup GPT does not match the original disk')
    step('Backup verified.')
    if action == 'restore':
        step('Restoring the original disk to PLAINTEXT. All later changes will be lost.')
        require(preflight(args) == (gpt, devices), 'disk changed during verification')
        run('sgdisk', '--load-backup=gpt.bin', args.disk)
        run('blockdev', '--rereadpt', args.disk)
        require(preflight(args) == (gpt, devices), 'restored GPT mismatch')
        run('dd', 'if=esp.img', f'of={esp}', 'bs=4M', 'conv=fsync', 'status=progress')
        run('cmp', 'esp.img', esp)
        # Partclone restores only allocated blocks. Don't leave a stale LUKS
        # header or stale data in the rest of the plaintext filesystem.
        idle(root)
        # blkdiscard refuses a recognized filesystem. Remove signatures only
        # on the explicitly confirmed restore target, never on swap.
        run('wipefs', '--all', root)
        run('blkdiscard', '--zeroout', root)
        run('partclone.ext4', '-r', '-s', 'root.partclone', '-O', root, '-L', work / 'restore.log')
        run('sync')
        require(filesystem(root, args)[0] == args.root_bytes, 'restored filesystem size mismatch')
        run('e2fsck', '-fn', root)
        step('Restored. Root is now PLAINTEXT.')


def fingerprint(device, offset):
    # LUKS2's subsystem field fits 47 characters. The digest must survive
    # losing the installer, including a second crash inside last-chunk repair.
    digest = hashlib.sha256()
    with open(device, 'rb') as stream:
        stream.seek(offset)
        for _ in range(SHIFT // MIB):
            block = stream.read(MIB)
            require(len(block) == MIB, f'short read from {device} at {stream.tell()}')
            digest.update(block)
    return 'fde-' + base64.urlsafe_b64encode(digest.digest()).decode().rstrip('=')


def save_header(root, work):
    snapshot = work / 'before-inspection.raw'
    if not snapshot.exists():
        run('dd', f'if={root}', f'of={snapshot}', 'bs=1M', 'count=16', 'iflag=fullblock', 'conv=fsync')
        require(snapshot.stat().st_size == SHIFT, 'short LUKS header snapshot')


def luks_state(root, args, luks_uuid, work):
    require(probe(root, 'TYPE') == 'crypto_LUKS' and probe(root, 'UUID') == luks_uuid,
            f'not the expected LUKS volume {luks_uuid}')
    # Even luksDump can repair stale redundant metadata. Preserve both
    # copies and the keyslot area verbatim and inspect a disposable copy.
    save_header(root, work)
    with tempfile.NamedTemporaryFile(dir=work) as scratch:
        with open(root, 'rb') as source:
            for _ in range(SHIFT // MIB):
                scratch.write(source.read(MIB))
        scratch.flush()
        require(scratch.tell() == SHIFT, 'short LUKS header read')
        inspect = ['cryptsetup', 'luksDump', '--type', 'luks2', '--header', scratch.name]
        dump = json.loads(output(*inspect, '--dump-json-metadata', root))
        info = output(*inspect, root).splitlines()
        require(f'UUID: {luks_uuid}' in [' '.join(line.split()) for line in info], 'unexpected LUKS header UUID')
    mandatory = dump['config'].get('requirements', {}).get('mandatory', [])
    segments = list(dump['segments'].values())
    jobs = [slot for slot in dump['keyslots'].values() if slot['type'] == 'reencrypt']
    require(all(s['encryption'] == CIPHER for s in segments if s['type'] == 'crypt'),
            f'expected only {CIPHER} encrypted segments')
    if not mandatory:
        require(not jobs and len(segments) == 1 and segments[0]['type'] == 'crypt'
                and int(segments[0]['offset']) == SHIFT and segments[0]['size'] == 'dynamic'
                and not segments[0].get('flags'), 'unexpected final LUKS layout')
        return 'encrypted'
    moved = [s for s in segments if 'backup-moved-segment' in s.get('flags', [])]
    final = [s for s in segments if 'backup-final' in s.get('flags', [])]
    require(mandatory == ['online-reencrypt-v2'] and len(jobs) == 1
            and jobs[0]['mode'] == 'encrypt' and jobs[0]['direction'] == 'backward'
            and jobs[0]['area']['type'] == 'datashift' and int(jobs[0]['area']['shift_size']) == SHIFT
            and len(final) == 1 and final[0]['type'] == 'crypt' and int(final[0]['offset']) == SHIFT
            and len(moved) == 1 and moved[0]['type'] == 'linear'
            and int(moved[0]['offset']) == args.root_bytes - SHIFT and int(moved[0]['size']) == SHIFT,
            'unrecognized reencryption operation; do not start over')
    # During recovery of the final chunk cryptsetup writes the encrypted
    # prefix, then wipes the moved copy *before* committing completion. Never
    # replay a partly wiped copy over the good encrypted prefix.
    subsystem = [line.split(':', 1)[1].strip() for line in info if line.startswith('Subsystem:')]
    require(subsystem == [fingerprint(root, args.root_bytes - SHIFT)],
            'data-shift fingerprint mismatch; do not repair or resume, restore the verified backup')
    # After the final hotzone commit but before the wipe, only the final
    # crypt segment is active. There is no next hotzone for 2.8.8 to resume.
    require(not any(s['type'] == 'crypt' and int(s['offset']) == SHIFT and s['size'] == 'dynamic'
                    and not s.get('flags') for s in segments),
            'interrupted final wipe; do not repair or retry, restore the verified backup')
    return 'pending'


def crypt(*command):
    # libcryptsetup logs wipe failure but can still return success. Watch
    # both streams on repair too: recovery may finish the very last chunk.
    step('+ cryptsetup', *command)
    started = time.monotonic()
    interrupted = False

    def interrupt(_signum, _frame):
        # The foreground process group includes cryptsetup. Let it finish
        # the current hotzone while we keep draining its diagnostic pipe.
        nonlocal interrupted
        interrupted = True

    previous = signal.signal(signal.SIGINT, interrupt)
    try:
        with subprocess.Popen(['cryptsetup', *command], stderr=subprocess.STDOUT, stdout=subprocess.PIPE) as process:
            messages = bytearray()
            for chunk in iter(lambda: process.stdout.read1(4096), b''):
                sys.stdout.buffer.write(chunk)
                messages.extend(chunk)
            status = process.wait()
    finally:
        signal.signal(signal.SIGINT, previous)
    with (Path(sys.argv[2]) / 'steps.log').open('ab') as stream:
        stream.write(messages)
    step(f'cryptsetup {command[0]}: {time.monotonic() - started:.2f}s, exit={status}')
    require(b'Failed to wipe unused data device area.' not in messages, 'cryptsetup failed to wipe the plaintext copy')
    require(not interrupted, 'interrupted; cryptsetup has exited, rerun to inspect and resume')
    if status and b'Device requires reencryption recovery. Run repair first.' in messages:
        return 'crashed'
    require(status == 0, f'cryptsetup {command[0]} exited {status}; inspect the log before rerunning')
    return 'success'


def check_tail(root, size, mapping):
    # cryptsetup 2.8.8 moves the first 16 MiB to the last 16 MiB for a 32M
    # reduction, then uses CRYPT_WIPE_RANDOM, not zeros. Compare every sector
    # against its original via the mapping *before* fsck or growth changes it.
    step('Checking the entire temporary plaintext area against the decrypted prefix.')
    minimum = 256
    with open(root, 'rb') as raw, open(mapping, 'rb') as clear:
        raw.seek(size - SHIFT)
        for index in range(SHIFT // 512):
            sector = raw.read(512)
            original = clear.read(512)
            # Random sectors normally have about 221 distinct byte values.
            # Also reject obvious partial/blank wipes, not just exact copies.
            minimum = min(minimum, len(set(sector)))
            require(len(sector) == len(original) == 512 and sector != original and minimum > 128,
                    f'unwiped or unreadable data-shift sector {index}; do not boot')
    step(f'No matching sectors; minimum distinct byte values per 512-byte sector: {minimum}.')


def fsck(device, *, interrupted_grow=False):
    command = ('e2fsck', '-f', '-p', device)
    first = command
    if interrupted_grow:
        # A crash while resize2fs rebuilds the reserved resize inode leaves
        # e2fsck 1.47.4 asking to recreate it (PR_0_RESIZE_INODE_INVALID).
        # Permit only that extra repair, never a general "yes" to corruption.
        config = Path(sys.argv[2]) / 'grow.conf'
        config.write_text('[problems]\n0x000030 = {\n    preen_ok = true\n}\n')
        first = ('env', f'E2FSCK_CONFIG={config}', *command)
    step('+', *first)
    status = subprocess.run(first).returncode
    require(status in (0, 1), f'e2fsck exited {status} on {device}; inspect before continuing')
    if status == 1 or interrupted_grow:
        # After any repair the unmodified forced pass must return clean.
        run(*command)


def close_mapping(root, mapping, luks_uuid):
    # An interrupted open may have activated the device without reporting
    # success. Only close our per-run name on this partition, even if udev
    # has not created the symlink yet. A second Ctrl+C must wait for close.
    previous = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT})
    try:
        holders = Path('/sys/class/block') / Path(root).name / 'holders'
        for holder in holders.glob('dm-*'):
            if (holder / 'dm/name').read_text().strip() == mapping.name:
                expected = f'CRYPT-LUKS2-{uuid.UUID(luks_uuid).hex}-{mapping.name}'
                require((holder / 'dm/uuid').read_text().strip() == expected, 'unexpected mapping UUID during cleanup')
                try:
                    step('+ cryptsetup close', mapping.name)
                finally:
                    subprocess.run(['cryptsetup', 'close', mapping.name], check=True, start_new_session=True)
                return
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, previous)


def encrypt(args, devices, work):
    _, root, swap = devices
    # Bind subsequent runs to this conversion without a state file on the
    # volatile installer. The UUID identifies the container, not a key.
    luks_uuid = str(uuid.uuid5(uuid.UUID(args.root_partuuid), args.fs_uuid))
    target = args.root_bytes - 64 * MIB
    require(target > 0 and target % 4096 == 0, 'unsupported root size')
    if probe(root, 'TYPE') == 'ext4':
        # blkid's safe probe skips LUKS2 secondary headers. A torn initial
        # header write can leave one alongside a clean ext4 superblock.
        signatures = output('wipefs', '--noheadings', '--output', 'TYPE', root)
        if signatures != 'ext4':
            save_header(root, work)
            raise SystemExit(f'unexpected signatures on {root}: {signatures}; restore the verified backup')
        size, _, clean = filesystem(root, args)
        # A cut inside resize2fs can leave the original size with an error
        # flag. Preen could clear the only evidence of an interrupted shrink.
        require(clean, 'dirty plaintext; do not retry the shrink, restore the verified backup')
        require(size in (args.root_bytes, target), 'unexpected plaintext size; do not shrink again')
        fsck(root)
        size, used, clean = filesystem(root, args)
        require(clean and used < target and size in (args.root_bytes, target),
                'after fsck, expected a clean filesystem that fits the shrink target')
        if size == args.root_bytes:
            run('resize2fs', root, f'{target // 1024}K')
            fsck(root)
        size, _, clean = filesystem(root, args)
        require(size == target and clean, 'ext4 did not shrink cleanly to the requested size')
        idle(root)
        require(crypt('reencrypt', '--encrypt', '--type', 'luks2', '--reduce-device-size', '32M',
                      '--cipher', CIPHER, '--uuid', luks_uuid, '--subsystem', fingerprint(root, 0), root)
                == 'success', 'initial encryption stopped')
    elif luks_state(root, args, luks_uuid, work) == 'pending':
        header = work / 'before-resume.luks'
        run('cryptsetup', 'luksHeaderBackup', root, '--header-backup-file', header)
        run('sync', header)
        if crypt('reencrypt', '--resume-only', root) == 'crashed':
            require(crypt('repair', root) == 'success', 'recovery failed')
            if luks_state(root, args, luks_uuid, work) == 'pending':
                require(crypt('reencrypt', '--resume-only', root) == 'success', 'resume after repair failed')

    require(luks_state(root, args, luks_uuid, work) == 'encrypted', 'reencryption still required; rerun to resume')
    mapping = Path('/dev/mapper') / work.name
    require_free_mapping(mapping)
    try:
        require(crypt('open', '--type', 'luks2', root, mapping.name) == 'success', 'activation failed')
        capacity = int(output('blockdev', '--getsize64', mapping))
        require(capacity == args.root_bytes - SHIFT, 'unexpected mapped size')
        check_tail(root, args.root_bytes, mapping)
        size, _, clean = filesystem(mapping, args)
        require(target <= size <= capacity, 'unexpected encrypted filesystem size')
        if size == capacity and clean:
            # Growth can commit the clean flag just before a power cut
            # skips the final forced check. Never infer that check from size.
            run('e2fsck', '-fn', mapping)
        else:
            fsck(mapping, interrupted_grow=not clean and size < capacity)
            if filesystem(mapping, args)[0] < capacity:
                run('resize2fs', mapping)
                fsck(mapping)
        size, _, clean = filesystem(mapping, args)
        require(size == capacity and clean, 'filesystem not clean and full-size after grow')
    finally:
        close_mapping(root, mapping, luks_uuid)
    require(preflight(args)[1] == devices, 'devices changed during conversion')
    # Never discard an active mapping. A repeat run on a finished disk must
    # not rewrite swap just to report success.
    zero = ['cmp', '-s', '-n', str(args.swap_bytes), swap, '/dev/zero']
    status = subprocess.run(zero).returncode
    require(status in (0, 1), 'could not read swap')
    if status == 1:
        check_swap(swap, args.swap_partuuid)
        run('blkdiscard', '--zeroout', swap)
        run(*zero)
    # Readback can see volatile drive cache, even on a retry after zeroout.
    # Flush the block device itself, not the filesystem containing its node.
    run('sync', swap)
    step('Done. Root encrypted and checked; old swap zeroed.')


def main():
    action, work = sys.argv[1], Path(sys.argv[2])
    args = arguments(action)
    gpt, devices = preflight(args)
    if action == 'encrypt':
        os.chdir(work)
        encrypt(args, devices, work)
    else:
        images(action, args, gpt, devices, work)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, SystemExit, KeyboardInterrupt) as error:
        if isinstance(error, SystemExit) and not error.code:
            raise
        try:
            step('STOP: interrupted' if isinstance(error, KeyboardInterrupt) else f'STOP: {error}')
        except OSError as logging_error:
            sys.exit(f'STOP: {error}; logging failed: {logging_error}')
        sys.exit(1)
