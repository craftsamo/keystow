# A probe for decision 0005, not part of keystow: puts side by side what each reader read from each case, and says
# where they agree.
import json
import sys

READERS = ["dotenv", "dotenv-expand-12", "dotenv-expand", "node", "python-dotenv"]
merged = {}
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as file:
        for case, read in json.load(file).items():
            merged.setdefault(case, {}).update(read)


def shown(read):
    if read is None:
        return "(not run)"
    return json.dumps(read, ensure_ascii=True, sort_keys=True)


agree, differ = [], []
for case in sorted(merged):
    reads = [merged[case].get(reader) for reader in READERS]
    same = all(read == reads[0] for read in reads)
    (agree if same else differ).append(case)
    print(("same   " if same else "DIFFER ") + case)
    if same:
        print("    all: " + shown(reads[0]))
    else:
        for reader, read in zip(READERS, reads):
            print(f"    {reader:14} {shown(read)}")
print()
print(f"{len(agree)} cases read alike by all {len(READERS)}, {len(differ)} read differently")
