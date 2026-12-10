# A probe for decision 0005, not part of keystow: writes one small dotenv file for each case into the directory given,
# so that real readers can be run over them. Every value is made up; none is a secret.
import os
import sys

CASES = {
    "plain": "KEY=abc123\n",
    "spaces-around-equals": "KEY = abc 123\n",
    "trailing-spaces": "KEY=abc   \n",
    "hash-inside": "KEY=abc#123\n",
    "hash-after-space": "KEY=abc #123\n",
    "dollar-name": "OTHER=other\nKEY=$OTHER/x\n",
    "dollar-brace": "OTHER=other\nKEY=pre${OTHER}post\n",
    "dollar-twice": "KEY=pa$$word\n",
    "dollar-digits": "KEY=$2b$10$abcdefghijklmnopqrstuv\n",
    "backslash-dollar": "KEY=cost\\$5\n",
    "backslash-n-unquoted": "KEY=a\\nb\n",
    "inner-quote": "KEY=it's\n",
    "json-unquoted": 'KEY={"a":1}\n',
    "single": "KEY='single quoted'\n",
    "single-dollar": "OTHER=other\nKEY='${OTHER} and $OTHER'\n",
    "single-backslash-n": "KEY='a\\nb'\n",
    "single-escaped-quote": "KEY='it\\'s'\n",
    "single-two-backslashes": "KEY='a\\\\b'\n",
    "single-hash": "KEY='abc#123'\n",
    "double": 'KEY="double quoted"\n',
    "double-n": 'KEY="line1\\nline2"\n',
    "double-r": 'KEY="a\\rb"\n',
    "double-t": 'KEY="a\\tb"\n',
    "double-two-backslashes": 'KEY="a\\\\b"\n',
    "double-escaped-quote": 'KEY="say \\"hi\\""\n',
    "double-dollar": 'OTHER=other\nKEY="pre${OTHER}post"\n',
    "double-hash": 'KEY="abc#123"\n',
    "backtick": "KEY=`backtick quoted`\n",
    "colon": "KEY: colon value\n",
    "empty": "KEY=\n",
    "bare": "KEY\n",
    "double-then-comment": 'KEY="value" # a comment\n',
    "single-then-comment": "KEY='value' # a comment\n",
    "double-then-text": 'KEY="value" more\n',
    "export": "export KEY=yes\n",
    "several-lines-double": 'KEY="first\nsecond"\n',
    "several-lines-single": "KEY='first\nsecond'\n",
    "given-twice": "KEY=first\nKEY=second\n",
    "unclosed-double": 'KEY="abc\nNEXT=next\n',
    "crlf": "KEY=abc\r\nNEXT=next\r\n",
    "byte-order-mark": chr(0xFEFF) + "KEY=abc\nNEXT=next\n",
    "key-with-dot": "my.key=abc\n",
    "key-with-dash": "my-key=abc\n",
}

directory = sys.argv[1]
for name, text in CASES.items():
    with open(os.path.join(directory, name + ".env"), "w", encoding="utf-8", newline="") as file:
        file.write(text)
print(len(CASES), "cases")
