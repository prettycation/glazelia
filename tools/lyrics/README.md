# Train a local lyric timing model

When only line timestamps are available, Glazelia can refine the default estimates with
a small model trained on your own word-timed LX Music cache. This is optional. Both
views share the result. The widget never trains, downloads a model or captures audio.

## Train and compare

Run these PowerShell commands from a checkout of Glazelia using Node.js with
`node:sqlite` available (tested on Node 26.15.1). No npm packages are needed.
Keep the same database snapshot for training and evaluation. The database is opened
read-only. A sufficiently large cache of distinct tracks with `raw/lxlyric` markers
is needed to populate all three splits. Choose unused output paths outside the checkout.

```powershell
$db = "$env:APPDATA\lx-music-desktop\LxDatas\lx.data.db"
$model = "$HOME\lyrics-lx.json"
node tools/lyrics/train.cjs $db $model
node tools/lyrics/evaluate.cjs $db $model
```

The evaluator hides word markers and compares the default and refined timelines on
the same tracks. It reports absolute errors in milliseconds for noninitial onsets
at boundaries shared with the original desktop splitter. Lower mean, median and P90
are better. `wins` counts tracks whose mean decreased. The training log reports a
different metric, validation error before the final timing constraints on eligible
onsets only. Check the held-out result before enabling a model.

### Optional Chinese and Japanese annotations

The LX-only model is a useful control. Adding GTSinger did not improve the overall
mean in our comparison. To try the combined model, review the
[dataset terms](https://huggingface.co/datasets/GTSinger/GTSinger/blob/main/dataset_license.md)
first. With `hfd` installed, fetch only the two metadata files.

```powershell
$gt = "$HOME\GTSinger"
hfd GTSinger/GTSinger --dataset --revision 4426c862beed558b7e1cb8a4dce7e8c0c83bb208 --include processed/Chinese/metadata.json processed/Japanese/metadata.json --local-dir $gt
$model = "$HOME\lyrics-zh-ja.json"
node tools/lyrics/train.cjs $db $model $gt
node tools/lyrics/evaluate.cjs $db $model
```

[GTSinger](https://huggingface.co/datasets/GTSinger/GTSinger) by Yu Zhang et al.,
[NeurIPS 2024](https://arxiv.org/abs/2409.13832), is licensed under
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/).
We order clips within a take and treat each clip as a synthetic line. We sum
`word_durs` to locate onsets and retain breath and rest durations while omitting
their tokens. These boundaries can differ from real LRC lines. The repository
includes no lyrics, dataset files or trained weights. Check the terms of your
training sources before sharing any outputs.

## Enable or disable

Set the variable in the PowerShell session that will launch YASB.

```powershell
$env:GLAZELIA_LYRICS_MODEL = Get-Content -LiteralPath $model -Raw
```

The variable holds the compact JSON itself. For persistent use, put
`GLAZELIA_LYRICS_MODEL=<single-line JSON>` in your private YASB configuration
folder's `.env` file. Start a fresh YASB process with the setting. An existing
process cannot inherit changes made in another shell. To disable, remove the
setting and restart. Missing, oversized or malformed weights leave the default
timing intact. Provider timestamps always win.

## Method

- Deduplicate marked texts and require five valid lines. Reserve every fifth eligible
  LX track in database order for comparison. Group likely variants by normalized
  title, identical normalized text or 18 distinct shared 12-character sequences.
  Exclude other members of test groups, then reserve roughly one in six remaining
  groups for validation. Drop GTSinger takes by title if any version matches a
  non-training LX title or shares a 12-character sequence with it. This heuristic
  cannot detect every cover or alternate transcription.
- Fit 397 parameters with Adam for 22 epochs using seed 111. Each GTSinger sample
  receives one eighth of an LX sample's weight. Keep the epoch with the lowest LX
  validation mean absolute error. The model uses 31 numeric features of line pace,
  repeated lines, script, punctuation and position. It has 12 tanh hidden units
  and predicts a bounded correction to the log of the estimated onset.
- The widget applies corrections when building a timeline. It keeps onsets ordered,
  limits extrapolation across breaks and skips lines outside 4–96 units or with
  unknown or very short gaps. Long pauses and sustained notes remain difficult.
  The evaluator measures agreement with cached markers and excludes rendering and
  player latency.

Run the regression tests with synthetic data using
`node --test .github/test-lyrics.cjs tools/lyrics/test-train.cjs`.
