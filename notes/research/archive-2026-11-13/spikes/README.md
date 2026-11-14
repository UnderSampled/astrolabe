# Unversioned `.spikes` source archive (2026-11-13)

**ARCHIVAL ONLY, inactive.** These are the hand-written source files of the
unversioned experiments that lived in the git-excluded `.spikes/`. The backpocket
C# spike stays inactive; nothing here is built, imported or run by the project.
Sources and logs that are not code went to the ignored
`output/retired-development/spikes-unversioned/`.

- `bench`: a GDScript/C# interop micro-benchmark project.
- `cscheck`: a C# compile check of the generated behaviour code.
- `tools`: measurement scripts for the spike runs.
- `lower/run.sh`: the generator for the C# AI-lowering experiment. Its output
  (119 `FixModel*.cs`, generated from game AI) is in `retired-development`.
- `wolves.json`: a route-check scenario.
- `godot-cs`: the C# Godot project. 268 of its 277 tracked-type files are
  byte-identical to branch `spike/csharp-ai-backend` (`godot/`). Only the five
  files here were unique; its two port saves went to `retired-development`.

| sha256 | Bytes | Path |
|---|---|---|
| `593325387d015eb03e014aef46267ad3eaf33cfe3053de525159c61955dfcf77` | 747 | `bench/bench.gd` |
| `03becf0eeca1c6e8715180fdf2d834d1f3ab30b1dea933b8c04a60aafafd0daa` | 1489 | `bench/CsCaller.cs` |
| `6231ac3486360a5318998352413c9caf6675aca94a1996b3b671244560a204f1` | 372 | `bench/export_presets.cfg` |
| `12a4286f40ad95c9dbcca6a7b8b73e7b7cf23ed5b7d79c2638006f8c746c6363` | 591 | `bench/gd_caller.gd` |
| `572eb5ca6a9608a236d55a9defcb563366d8d39d948d6ba55ecef54df3592582` | 217 | `bench/InteropBench.csproj` |
| `c9cf83e95ddc6fcc514cf67071929588856539e69052efb16050e66f52923194` | 1693 | `bench/InteropBench.sln` |
| `b10afcd1cdff0b5096152b6de73fdef6ccc898123c056ceb6dfd85b03d473796` | 153 | `bench/project.godot` |
| `25ec3164425f4cb53aebdbea51593e9cbebc459d68b5578bd59d1f124c96d889` | 194 | `bench/runtime.gd` |
| `a8a88fc1d0e5176183bfe29f305808561bea069cf10358a7edae972670fc3a9f` | 131 | `bench/tiny.gd` |
| `6d71320e47a4abcec31a4304f984dd76337698f37cc176d3422f166610424403` | 502 | `cscheck/Check.csproj` |
| `98eb99d0c846ac4f4820f4ac6e00fa1712f626508a7d4abf6fbe8caf6b970856` | 162 | `cscheck/errs.txt` |
| `75d1da3cf0abf2e693851057c6636837ae483a6423bb42bd5c1aa96d82f82b97` | 1905 | `tools/analyze.py` |
| `02319ab6d74cd0e2e034684671897096d32780d12035862dc5adf37213fe4d9a` | 1592 | `tools/measure.sh` |
| `39adf262a392f232260c01d1414dbed1be58f999b760a0959429abee2c8f4d52` | 506 | `lower/run.sh` |
| `a5a75f036891600582ef0cb4c1b78f337505e2ba173e318ad020c9e3dd7dc39c` | 350 | `wolves.json` |
| `588c0e6876d72a0042dd6a723499fd1e46286de79aa146ac9724bd23187abdab` | 983 | `godot-cs/project.godot` |
| `7f82c2462133335aba19bbcead89443bc1dd8c6dec76a60d67fb2a92803e4a38` | 287 | `godot-cs/Astrolabe.csproj` |
| `6c999b2061e2f8c6b041868d9423efb4660258e3781cea82f86a9419118a6fc2` | 1687 | `godot-cs/Astrolabe.sln` |
| `6c44505d077f9e8684c36d9e7c2f80754213bc3fab7c2991dc1e63db63cb2ee9` | 659 | `godot-cs/export_presets.cfg` |
| `a75b8186c834473b660f9550a7d38df178b06afee385f278851390133db2cf74` | 2487 | `godot-cs/game/script_warmup.gd` |

The retired `.spikes` content that is not archived here was regenerable. Godot
`.godot` caches, C# `bin`/`obj`, the remaining `godot-cs` files (on
`spike/csharp-ai-backend`) and three exported builds were dropped:

| Prefix of sha256 | Bytes | File |
|---|---|---|
| `d776f83ae09d82cf` | 73672920 | `export-cs/astrolabe.x86_64` |
| `4f8da03cdee14d99` | 290646572 | `export-cs/astrolabe.pck` |
| `d776f83ae09d82cf` | 73672920 | `export-gd/astrolabe.x86_64` |
| `d0b79e97b836ef85` | 294373556 | `export-gd/astrolabe.pck` |
| `8a9423a484750003` | 73881912 | `export-gd-dbg/astrolabe.x86_64` |
| `6fb99da820716321` | 3692 | `benchpck/bench.pck` |
