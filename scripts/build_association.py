#!/usr/bin/env python3
"""Build shared/association/association.txt from the pinned wanxiang-mini word lists.

Each line is `context<TAB>next next next`, most frequent first. Lines are sorted by UTF-8 bytes so
both apps can binary-search the file without parsing it. A longer dictionary phrase such as
今天晚上 (with its frequency) is evidence that 晚上 follows 今天.
"""

import argparse
import re
from collections import defaultdict
from pathlib import Path
from zipfile import ZipFile

from prepare_android_wanxiang import verify

ROOT = Path(__file__).resolve().parents[1]
DICTS = ("jichu", "duoyin", "diming", "mingren", "zi")
HAN = re.compile(r"[\u3400-\u9fff]+")
MAX_CONTEXT = 4
MAX_NEXT = 4
PER_CONTEXT = 12
# Rarer continuations are mostly fragments of names and fixed expressions.
MIN_WEIGHT = 300
SINGLE_MIN_WEIGHT = 2000
# After a word, a lone character is useful only if it stands on its own (我们+都) or completes a
# frequent word (工作+室). Anything else is usually the start of a cut-off word (我们的+国).
STANDALONE = set(
    "的了是在我你他她它您也就都不没有要会能可去来说看想吃喝做用给跟和与或把被让到过着吗呢吧啊呀哦啦嘛哈"
    "个点些里上下中外前后时人事很太最更好多少大小再又还才只从对向比为但而等买玩睡走回开写问叫找拿送带打"
    "那这谁几每各两一二三")
WORD_ENDING_WEIGHT = 5000


def words(archive):
    found = {}
    with ZipFile(archive) as source:
        names = {name.rsplit("/", 1)[-1]: name for name in source.namelist()}
        for dictionary in DICTS:
            body = False
            for line in source.read(names[f"{dictionary}.dict.yaml"]).decode("utf-8").splitlines():
                if not body:
                    body = line == "..."
                    continue
                fields = line.split("\t")
                if len(fields) < 3 or not HAN.fullmatch(fields[0]):
                    continue
                try:
                    weight = float(fields[2])
                except ValueError:
                    continue
                found[fields[0]] = max(found.get(fields[0], 0), weight)
    return found


def associations(found):
    following = defaultdict(list)
    for phrase, weight in found.items():
        for size in range(1, min(len(phrase) - 1, MAX_CONTEXT) + 1):
            context, rest = phrase[:size], phrase[size:]
            if len(rest) > MAX_NEXT or context not in found or rest not in found:
                continue
            if weight < (SINGLE_MIN_WEIGHT if size == 1 else MIN_WEIGHT):
                continue
            if size > 1 and len(rest) == 1 and rest not in STANDALONE and weight < WORD_ENDING_WEIGHT:
                continue
            # 你好运 is 你 + 好运, so it says little about what follows 你好.
            if size > 1 and found.get(context[-1] + rest, 0) > weight:
                weight *= 0.3
            following[context].append((-weight, rest))
    return {context: rank(items) for context, items in following.items()}


def rank(items):
    items.sort()
    kept = []
    for _, rest in items:
        # 今天下 is only the start of the more frequent 今天下午.
        if not any(better.startswith(rest) for better in kept):
            kept.append(rest)
    return kept[:PER_CONTEXT]


def render(table):
    lines = sorted((f"{context}\t{' '.join(items)}\n".encode() for context, items in table.items()),
                   key=lambda line: line.split(b"\t", 1)[0])
    return b"".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, default=ROOT / "android/.deps/wanxiang-mini.zip")
    parser.add_argument("--out", type=Path, default=ROOT / "shared/association/association.txt")
    args = parser.parse_args()
    verify(args.archive)
    data = render(associations(words(args.archive)))
    args.out.write_bytes(data)
    print(f"{args.out}: {data.count(10)} contexts, {len(data)} bytes")


if __name__ == "__main__":
    main()
