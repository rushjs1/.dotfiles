# When a saved frame saves time

For a stable design, reuse the snapshot after each code edit. Refresh before claiming a match to the latest design. A large file alone does not predict how long a scoped read takes.

## Hosted Figma

On December 11, 2026, a repeated geometry check took **825 ms** with a saved frame and **1,985 ms** with a fresh Figma MCP read. Reuse cut median time by **58.4%**. The first capture and check took 4,342 ms, including a 3,442 ms read. Counting that first check on both paths, seven checks took 9.36 s with reuse and 16.23 s with repeated reads.

The draft contained 1,024 editable copies of an alert adapted from the [Nuxt UI v4 kit by Nuxt](https://www.figma.com/community/file/1544369209862884086) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The page contained 15,685 layers. The target was one 1,608 × 584 block with 16 alerts. Each arm opened a fresh Chromium process and checked the block and all 16 alerts for width and height.

All times below are milliseconds. Odd pairs ran the read first. Even pairs ran the saved check first.

| Pair | Hosted `get_metadata` | Import | Browser after read | Total with read | Total with snapshot |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1575 | 5.567 | 795.133 | 2375.700 | 882.272 |
| 2 | 1162 | 5.635 | 808.750 | 1976.385 | 846.674 |
| 3 | 932 | 5.897 | 815.860 | 1753.757 | 820.498 |
| 4 | 1181 | 5.838 | 806.519 | 1993.357 | 818.346 |
| 5 | 1145 | 5.332 | 870.648 | 2020.980 | 817.870 |
| 6 | 931 | 5.552 | 832.952 | 1769.504 | 829.543 |

The read path sums the connected client's tool time, the in-process outline import and the `verify` CLI. Both paths exclude agent reasoning, orchestration between stages and initial authentication. The median tool call took 1,154 ms. Every read returned identical text. All 34 checks matched in every pair. Changing only the last alert's width from 384 to 383 CSS px produced one finding. This test covers geometry on one draft and connection. It does not measure hosted screenshots, native comment retrieval or simultaneous editors.

## Local exports

OpenFig MCP 0.4.2 read each export over stdio. Each repeated visual check requested an outline and 1× render concurrently from a warm server or reused the same dimensions and PNG. Both paths compared the same browser rendering. The table gives medians and full ranges in milliseconds for eight alternating pairs per row.

| Task | Read again | Reuse | Median time saved |
| --- | ---: | ---: | ---: |
| AG Grid row, fresh browser | 1,832 (1,807 to 2,251) | 1,093 (1,059 to 1,118) | 40.3% |
| Material 3 messages, fresh browser | 1,128 (1,099 to 1,158) | 966 (944 to 995) | 14.4% |
| Nuxt alert, fresh browser | 973 (962 to 1,084) | 980 (923 to 999) | Inconclusive |
| AG Grid row, running browser | 972 (966 to 1,007) | 284 (282 to 310) | 70.8% |
| Material 3 messages, running browser | 317 (314 to 371) | 184 (182 to 184) | 42.1% |
| Nuxt alert, four readers, running browsers | 298 (285 to 1,003) | 249 (234 to 263) | 16.5% |
| Three-screen checkout audit | 4,159 (4,118 to 4,298) | 3,421 (3,365 to 3,468) | 17.7% |

Nuxt had 315,274 non-removed records, but the small alert took only 21 ms to read again. Launching a browser took most of the time. The four-reader row used a derivative with 2,048 synthetic OpenPencil threads and 12,288 replies across 128 author labels. The readers checked the design only. With zero threads, the corresponding medians were 299 and 247 ms.

The checkout comparison used three concurrent pairs of design reads, six geometry checks, three images and three recordings. Both paths found the same existing visual differences. A separate audit checked 50 properties from OpenPencil and detected an added text defect.

## Repeat the comparison

1. Fix the file revision, frame, selectors, viewport, and required evidence. Capture once and record the first check separately.
2. Alternate at least six pairs on the same machine. Time a scoped MCP read, [import](capture.md) and fresh browser check. Pair it with the same browser check using the saved snapshot.
3. Check the returned fields, reference hashes, differences and changed pixels. Count failed reads separately. Stop on rate limits.
4. Compute the saving as `100 × (1 − median(saved) / median(read again))`. Here a material gain required at least 20%, a saving in every pair, identical findings and non-overlapping time ranges. A change smaller than the observed noise remains inconclusive.
