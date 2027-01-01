"""Check the exact public test bundles before upload. Usage: python portal/verify_kits.py KIT_DIRECTORY"""
import hashlib
import json
from pathlib import Path
import sys
from urllib.parse import urlparse
from zipfile import ZipFile


def check(condition, message):
    if not condition:
        raise ValueError(message)


def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
        h.update(chunk)
    return h.hexdigest()


def verify(folder):
    manifest = json.loads((Path(__file__).resolve().parents[1] / 'website/release.json').read_text('utf8'))
    android = manifest['android']
    apk = f"RemoteLink-{android['build']}-universal-release.apk"
    installers = set()
    for key in ('standard', 'firewall', 'linux'):
        url = urlparse(manifest['publicDownloads'][key])
        path = folder / Path(url.path).name
        info = manifest['files'][key]
        check(path.stat().st_size == info['bytes'], f'{key} size mismatch')
        with path.open('rb') as stream:
            check(digest(stream) == info['sha256'], f'{key} hash mismatch')
        with ZipFile(path) as archive:
            names = archive.namelist()
            check(len(set(names)) == len(names) and all(Path(n).name == n and '/' not in n and chr(92) not in n and ':' not in n for n in names), 'Invalid ZIP paths')
            sums = {}
            for line in archive.read('SHA256SUMS.txt').decode('utf-8-sig').splitlines():
                sha, name = line.split(None, 1)
                check(name not in sums, 'Duplicate checksum')
                sums[name] = sha
            check(set(sums) == set(names) - {'SHA256SUMS.txt'}, 'Incomplete checksum list')
            for name, sha in sums.items():
                with archive.open(name) as stream:
                    check(digest(stream) == sha, f'{name} checksum mismatch')
            check(archive.read('START HERE.txt').strip(), 'Missing guide')
            check(sums[apk] == android['sha256'] and archive.getinfo(apk).file_size == android['bytes'], 'APK mismatch')
            if key == 'linux':
                check({'RemoteLink.Linux.dll', 'start.sh', 'desktop.py', 'qr.py'} <= set(names), 'Missing Linux files')
            else:
                installer, = [n for n in names if n.endswith('.exe')]
                installers.add(sums[installer])
            print(path.name, 'verified')
    check(len(installers) == 1, 'Expected identical Windows installers')


if __name__ == '__main__':
    verify(Path(sys.argv[1]))
