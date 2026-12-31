# Updating the bundled lyrics libraries

[Update lyrics libraries](../workflows/update-lyrics-libraries.yml) runs on Mondays at 04:23 UTC. To run it manually, choose the default branch in the Actions tab. The repository must [allow GitHub Actions to create pull requests](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository#preventing-github-actions-from-creating-or-approving-pull-requests).

The updater checks stable releases within the pinned npm major versions and follows the KuGouMusicApi `decodeLyrics` function. Review major upgrades, changed license text and conflicts with the Qt adaptations manually. A skipped source keeps its current version and produces a warning if other updates proceed. If a check fails and there are no other updates, the run fails.

A successful test run can open one update PR at a time. Closing it skips that combination of versions. To reconsider the same versions, reopen the PR. The workflow never force-pushes or merges. Review the changes before [approving the Windows checks](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow#triggering-a-workflow-from-a-workflow), which exercise both codecs in YASB.

## Local checks

Run from the repository root with Node.js 24, Git and tar. The first two commands contact upstream servers. Use a clean working tree for the second command, which writes the proposed changes.

```sh
node .github/lyrics-libraries/update.cjs --check
node .github/lyrics-libraries/update.cjs
node --test .github/test-lyrics*.cjs
```

`--check` validates the pinned archives, license notices, source markers and pako wrapper. The QRC and KRC modules include local edits, so review their diffs alongside the synthetic codec tests.
