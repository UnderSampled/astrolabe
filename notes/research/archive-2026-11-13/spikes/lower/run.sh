#!/bin/sh
cd /home/stephen/Projects/astrolabe/.spikes/csharp-backend
CARGO_TARGET_DIR=$PWD/target cargo build --release --locked 2>&1 | grep -E "^error" -A8 | head -40
rm -f ../lower/*.cs
./target/release/astrolabe lower-ai-csharp $(find godot/generated/hype/levels/manoir/ai godot/generated/hype/levels/brigand/ai -name '*.gd') --out ../lower 2> ../lower/errors.txt
grep -A1 "^==" ../lower/errors.txt | grep -v "^==\|^--" | sed -E 's/[0-9]+/N/g' | cut -c1-150 | sort | uniq -c | sort -rn | head -${1:-15}
