# To do

Open work items for Paper B. Questions only someone else can answer go in
`OPEN-QUESTIONS.md` instead.

## Cloze coding

- **Codebook (optional, for the methods section).** One document describing
  how every cloze column is assigned, with decision rules and examples. The
  pieces exist: `DATA.md` (cloze section), `shared/cloze_review/README.md`,
  and the rules in `shared/common_schema.R`.
- **Done (2026-10-08).** Blind coding: `cloze_code` 94.7% agreement (kappa
  .93), coreference 100%, nonsense 88.7% (kappa .61). Rule fixes from it:
  office adjectives count, office nouns after "of", misspellings, titles
  before names count as the name. Review of 289 priority completions done;
  all hand decisions (417 completions) are applied in the prep via
  `shared/cloze_hand_review.csv`. Robustness set `all_pronoun_clozes` keeps
  nonsense-flagged completions with a pronoun referring to the office-holder
  (adds 6 sessions, all 2024 *they*); we rely on it instead of refining
  pasted / AI-generated detection.
- Optional: collapse the nonsense reasons (`single_word` and
  `doesnt_make_sense` were used interchangeably for single words) if the
  reason is ever used.
- Optional: "precident" misspelling for the office noun (only hand-coded
  so far).

## Party affiliation vs. stated candidate preference

Among 2020 post-election sessions passing the quality checks, only 62% of
self-described Republicans preferred the Republican candidate (79%
pre-election; 90–94% for quality-passing 2020 Democrats, 90–97% for both
parties in 2024 before quality checks). Not a
coding error (checked 2026-10-07: preference is parsed from the candidate
name; the drop holds for both the president and vice-president questions).
Decide later whether to: group by stated preference instead of / as well
as affiliation; treat affiliation–preference disagreement as a consistency
check; or leave as is.

## Models (see analysis/models/)

- Focus is mainly on Maze (the clearer measure); SPR is secondary.
- Coding (confirmed 2026-10-08): pronoun 1 as a 3-level factor with *he* as
  reference, pre/post as ±0.5, maximal by-item random effects.
- Pronoun 2 (decided 2026-10-09): 2 x 2 x 2, he/she second pronoun x
  match/mismatch x pre/post, they–they dropped; centered ±0.5 (she, mismatch
  = +0.5). Uncorrelated item random effects (`||`) for Maze and SPR (maximal:
  21 divergent transitions for Maze 2020).
- All 14 main fits (7 specs x 2 studies) done locally 2026-10-09 (each takes
  minutes; no cluster needed). RT models start from data-scale inits
  (`rt_inits`). R-hat <= 1.01, bulk ESS >= 435. Divergences: maze_pronoun_2
  2020 has 13/4000 (adapt_delta 0.99 didn't help; they cluster at small
  sigma, ~26 vs. ~58 ms; a sigma prior away from 0 might fix it, undecided);
  maze_pronoun_1 2020 had 15 and 2 refit with seeds 1 and 2 (not stuck).
  Results: `analysis/models/model_results.Rmd` / `.html` (Maze vs. SPR side
  by side first; summaries saved to `analysis/models/summary/`).
- SPR region (decided 2026-10-08): arithmetic mean RT (ms, linear scale) of
  the pronoun and the next three words, one row per session, ex-Gaussian like
  Maze. A session's region is dropped if any of the four words is outside the
  RT window. Alternatives to consider later:
  - word-level model with word position (and word length) as predictors and
    session random effects, instead of averaging
  - the pronoun alone, or spillover words only
  - sum or geometric mean instead of the arithmetic mean (2016: log of
    pronoun + 4 summed; 2024: geometric mean of pronoun + 3)
  - residualized RTs (2016, 2024) vs. raw
  - keep the region when only some words are out of window (mean of the rest)
- SPR models (decided 2026-10-09): shifted lognormal with reading speed as
  a predictor (`speed_c`: mean log RT on the passage before pronoun 1,
  centered per fit). Speed explains ~70% of the variance in log region RT;
  95% CrIs on the pronoun contrasts are 30-55% narrower than with the
  ex-Gaussian on raw ms. Open: the SPR prediction plots show the average
  reader (speed 0) but the crosses are raw cell means, so they sit above the
  points; either average predictions over sessions' speeds or relabel. Open:
  whether speed should be a predictor for Maze too (not checked).
- Maze models use `exgaussian()` (decided 2026-10-07: RTs are strongly
  right-skewed; ex-Gaussian fit Maze best, shifted lognormal fit SPR slightly
  better). The tail (`beta`) varies by condition x round (decided
  2026-10-09; with a shared `beta`, Maze model means sat well off some
  observed cell means, e.g. 2024 he–she post: observed ~2300 ms, model
  ~1730 ms; now ~2150 ms). No item random effects on `beta` yet.
- Add model versions with gender / politics (party, preference) as predictors.

## Robustness: demographic match

Pre and post samples are different people, so a pre/post difference could
partly reflect who was recruited in each round. Possible robustness check:
compare rounds on demographically matched samples (or reweight one round to
the other's demographics). Not yet decided which variables to match on.
