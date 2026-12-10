# A probe for decision 0005, not part of keystow: reads each dotenv file of a directory with python-dotenv and prints
# what it read as JSON.
import json
import logging
import os
import sys

from dotenv import dotenv_values

logging.disable(logging.CRITICAL)
directory = sys.argv[1]
results = {}
for name in sorted(os.listdir(directory)):
    if not name.endswith(".env"):
        continue
    try:
        read = dict(dotenv_values(os.path.join(directory, name)))
    except Exception as error:  # noqa: BLE001
        read = {"(error)": str(error)[:80]}
    results[name[: -len(".env")]] = {"python-dotenv": read}
sys.stdout.write(json.dumps(results))
