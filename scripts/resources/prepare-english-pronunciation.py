#!/usr/bin/env python3
"""Convert a pinned CMUDict  dictionary to a sorted first-pronunciation TSV."""
import hashlib
import pathlib
import re
import sys
REV = "74790861f652b15e4ac49015a90074ad62a27690"
SHA = "81917843c7f44ce2b094ac63873c2c7a4cf802040792c455ba3ca406891c3d22"
path = pathlib.Path(sys.argv[1])
raw = path.read_bytes()
assert hashlib.sha256(raw).hexdigest() == SHA, "Unexpected CMUdict source"
words = {}
for line in raw.decode("utf-8").splitlines():
    body = line.partition(" #")[0]
    word, sep, phones = body.partition(" ")
    if not sep or not re.fullmatch(r"[a-z']+(?:-[a-z']+)*", word):
        continue
    assert re.fullmatch(r"[A-Z]+[012]?(?: [A-Z]+[012]?)*", phones), repr(line)
    assert word not in words
    words[word] = phones
with open(sys.argv[2], "w", encoding="ascii", newline="\n") as out:
    for word in sorted(words):
        out.write(word + "\t" + words[word] + "\n")
print("Entries:", len(words))
