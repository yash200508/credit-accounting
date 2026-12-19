"""Encrypted, authenticated backup files. Only the offline drill needs an age identity."""
from __future__ import annotations

import datetime as dt
import gzip
import hashlib
import hmac
import json
import os
from pathlib import Path
import uuid

import pyrage
from pyrage import x25519

ROOT = Path(__file__).resolve().parents[2]
BLOCK = 4 * 1024 * 1024


def require(test, message):
    if not test:
        raise ValueError(message)


def safe_folder(path):
    resolved = Path(path).resolve()
    require(not resolved.is_relative_to(ROOT) or resolved.is_relative_to(ROOT / ".local-backups"),
            "Keep backups outside the repository")
    return resolved


def auth_key():
    raw = bytes.fromhex(os.environ["BUNK_MANIFEST_KEY_HEX"])
    require(len(raw) == 32, "Use an independent 256-bit authentication key")
    return raw


def blocks(iterator):
    buf = bytearray()
    for chunk in iterator:
        view = memoryview(chunk)
        while view:
            take = min(BLOCK - len(buf), len(view))
            buf.extend(view[:take])
            view = view[take:]
            if len(buf) == BLOCK:
                yield bytes(buf)
                buf.clear()
    if buf:
        yield bytes(buf)


def write_new(path, data):
    with path.open("xb") as sink:
        sink.write(data)
        sink.flush()
        os.fsync(sink.fileno())


class Bundle:
    """A new directory becomes readable as a snapshot only after a signed manifest."""

    def __init__(self, folder, kind):
        self.key = auth_key()
        self.recipient = x25519.Recipient.from_str(os.environ["BUNK_AGE_RECIPIENT"])
        now = dt.datetime.now(dt.timezone.utc)
        self.path = safe_folder(folder) / f"{kind}-{now:%Y%m%dT%H%M%SZ}-{uuid.uuid4().hex[:10]}"
        self.path.mkdir(mode=0o700, parents=True, exist_ok=False)
        self.manifest = dict(format=1, created=now.isoformat(), kind=kind, records=[])
        self.counter = 0

    def add(self, stream, **metadata):
        record = dict(metadata, parts=[], size=0)
        for block in blocks(stream):
            encrypted = pyrage.encrypt(gzip.compress(block, compresslevel=5), [self.recipient])
            write_new(self.path / f"{self.counter:08d}.age", encrypted)
            record["parts"].append(hashlib.sha256(encrypted).hexdigest())
            record["size"] += len(block)
            self.counter += 1
        self.manifest["records"].append(record)
        return record

    def finish(self):
        require(self.manifest["records"] or self.manifest["kind"] == "storage", "Empty backup")
        metadata = json.dumps(self.manifest, ensure_ascii=False).encode()
        ciphertext = pyrage.encrypt(metadata, [self.recipient])
        write_new(self.path / "manifest.age", ciphertext)
        write_new(self.path / "manifest.hmac", hmac.digest(self.key, ciphertext, "sha256"))
        return self.path


def identity(path):
    lines = Path(path).read_text(encoding="utf8").strip().splitlines()
    choices = [line for line in lines if line.startswith("AGE-SECRET-KEY-")]
    require(len(choices) == 1, "Expected one age identity")
    return x25519.Identity.from_str(choices[0])


def open_bundle(folder, key, secret):
    path = safe_folder(folder)
    meta = (path / "manifest.age").read_bytes()
    require(hmac.compare_digest((path / "manifest.hmac").read_bytes(), hmac.digest(key, meta, "sha256")),
            "Manifest authentication failed")
    manifest = json.loads(pyrage.decrypt(meta, [secret]))
    require(manifest["format"] == 1, "Unknown format")
    offset = 0
    for record in manifest["records"]:
        record["offset"] = offset
        offset += len(record["parts"])
    return manifest


def read_blocks(folder, record, secret):
    count = 0
    for index, expected in enumerate(record["parts"], record["offset"]):
        encrypted = (Path(folder) / f"{index:08d}.age").read_bytes()
        require(hmac.compare_digest(hashlib.sha256(encrypted).hexdigest(), expected), "Damaged backup")
        block = gzip.decompress(pyrage.decrypt(encrypted, [secret]))
        count += len(block)
        yield block
    require(count == record["size"], "Partial record")


def verify(folder, secret, extract=None):
    manifest = open_bundle(folder, auth_key(), secret)
    if extract:
        target = safe_folder(extract)
        target.mkdir(mode=0o700, parents=True, exist_ok=False)
    for index, record in enumerate(manifest["records"]):
        data = read_blocks(folder, record, secret)
        if extract:
            # Never interpret a storage object name or database value as a file path.
            with (target / f"{index:08d}.bin").open("xb") as sink:
                for chunk in data:
                    sink.write(chunk)
        else:
            for _ in data:
                pass
    if extract:
        write_new(target / "manifest.json", json.dumps(manifest, ensure_ascii=False, indent=2).encode())
    return manifest
