#!/usr/bin/env python3
"""Install only pinned arm64 speech libraries and C headers into ignored build cache."""
import hashlib
import json
import pathlib
import shutil
import tempfile
import tarfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
CACHE = ROOT / '.build/android-media'
LOCK = json.loads((ROOT / 'Dependencies/android-media.lock.json').read_text())

def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()

def download(url, relative, sha):
    path = CACHE / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and digest(path) == sha:
        return path
    temp = path.with_suffix(path.suffix + '.partial')
    with urllib.request.urlopen(url, timeout=90) as response, temp.open('wb') as out:
        while block := response.read(1024 * 1024):
            out.write(block)
    if digest(temp) != sha:
        temp.unlink()
        raise RuntimeError(f'Digest mismatch: {relative}')
    temp.replace(path)
    return path

def install_whisper():
    """Verify every file against the pinned archive before selecting this source."""
    whisper = LOCK['whisper']
    archive = download(whisper['url'], whisper['archive'], whisper['sha256'])
    name = whisper['sourceDirectory']
    if name != 'whisper.cpp-' + whisper['commit']:
        raise RuntimeError('Invalid Whisper source directory')
    target = CACHE / name
    with tarfile.open(archive, 'r:gz') as tar:
        entries = {}
        for member in tar.getmembers():
            parts = pathlib.PurePosixPath(member.name).parts
            if (not parts or parts[0] != name or any(p in ('.', '..') for p in parts)
                    or not (member.isfile() or member.isdir())):
                raise RuntimeError('Unsafe Whisper source member')
            if member.isfile():
                relative = pathlib.Path(*parts[1:])
                if relative in entries or member.size > 100_000_000:
                    raise RuntimeError('Invalid Whisper source member')
                entries[relative] = member
        if not entries:
            raise RuntimeError('Empty Whisper source archive')

        def matches():
            if target.is_symlink() or not target.is_dir():
                return False
            actual = {p.relative_to(target) for p in target.rglob('*') if p.is_file()}
            if actual != set(entries) or any(p.is_symlink() for p in target.rglob('*')):
                return False
            return all(digest(target / relative) ==
                       hashlib.sha256(tar.extractfile(member).read()).hexdigest()
                       for relative, member in entries.items())

        if matches():
            return
        with tempfile.TemporaryDirectory(dir=CACHE, prefix='.whisper-source-') as temporary:
            staged = pathlib.Path(temporary) / name
            staged.mkdir()
            for relative, member in entries.items():
                dest = staged / relative
                dest.parent.mkdir(parents=True, exist_ok=True)
                with tar.extractfile(member) as source, dest.open('wb') as output:
                    shutil.copyfileobj(source, output)
                dest.chmod(member.mode & 0o777)
            if target.is_symlink() or target.is_file():
                raise RuntimeError('Unsafe Whisper source cache target')
            if target.exists():
                shutil.rmtree(target)
            staged.replace(target)
        if not matches():
            raise RuntimeError('Whisper source verification failed')


def main():
    install_whisper()
    sherpa = LOCK['sherpa']; ort = LOCK['onnxruntime']
    archive = download(sherpa['url'], 'sherpa.tar.bz2', sherpa['sha256'])
    entries = {
        'jniLibs/arm64-v8a/libsherpa-onnx-c-api.so': sherpa['arm64CAPI_SHA256'],
        'jniLibs/arm64-v8a/libonnxruntime.so': ort['arm64SHA256'],
    }
    with tarfile.open(archive, 'r:bz2') as tar:
        for path, sha in entries.items():
            member = tar.getmember('./' + path)
            if not member.isfile() or member.size > 100_000_000:
                raise RuntimeError('Unsafe runtime archive member')
            target = CACHE / path
            target.parent.mkdir(parents=True, exist_ok=True)
            if target.is_file() and digest(target) == sha:
                continue
            temp = target.with_suffix('.partial')
            with tar.extractfile(member) as source, temp.open('wb') as output:
                while block := source.read(1024 * 1024):
                    output.write(block)
            if digest(temp) != sha:
                raise RuntimeError('Runtime library digest mismatch')
            temp.replace(target)
    download(f"https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/{sherpa['sourceCommit']}/sherpa-onnx/c-api/c-api.h", 'include/sherpa-onnx/c-api/c-api.h', sherpa['cApiHeaderSHA256'])
    download(f"https://raw.githubusercontent.com/microsoft/onnxruntime/v{ort['headerVersion']}/include/onnxruntime/core/session/onnxruntime_c_api.h", 'include/onnxruntime/onnxruntime_c_api.h', ort['headerSHA256'])
    print('Pinned Android offline media dependencies verified')

if __name__ == '__main__':
    main()
