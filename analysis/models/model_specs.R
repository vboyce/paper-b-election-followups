# Model specifications: write formulas (and later priors) here.
#
# Each entry of `model_specs` names a dataset from build_model_data()
# (analysis/models/model_data.R) and gives a brms formula and family. A
# formula left as NULL is not fitted; the fitting script stops if asked to
# fit one.
# An optional `init` is a function of the model's data that returns starting
# values for some parameters (the same for every chain); others start at
# Stan's default random inits.
#
# Variables available in every dataset (one value per session):
#   session_id          participant/session (one trial each, so usually not a grouping factor)
#   study               factor: "2020", "2024"
#   study_c             2020 = -0.5, 2024 = +0.5
#   round               factor: "pre", "post"
#   round_c             pre = -0.5, post = +0.5
#   task                "maze", "spr", "cloze" (or "mazerace", not in these datasets)
#   task_order          factor: "task_first", "event_first" (sliders before the task)
#   task_first          TRUE if the critical task came before the sliders
#   expectation_target  factor: "president", "vice_president" (2020 only; NA in 2024)
#   party               factor: "Democrat", "Republican", "Independent", "other / none / didn't say"
#   preference          factor: "democratic_candidate", "republican_candidate", "neither_or_no_answer"
#   expect_prob_dem     the session's slider P(Democratic candidate wins); NA if all sliders were 0
#
# Reading datasets: maze_pronoun_1, maze_pronoun_2, spr_pronoun_1, spr_pronoun_2
#   One row per session. Maze: the pronoun word. SPR: the region = the pronoun
#   and the next three words, pooled (decided 2026-10-08; alternatives in the to-do list).
#   item                sentence item (sentence 1 for *_pronoun_1, sentence 2 for *_pronoun_2),
#                       prefixed with the study: "2020-3", "2024-7"
#   pronoun_1           factor: "he" (reference), "she", "they"
#   pronoun_2           factor: "he" (reference), "she", "they"
#   pronoun_pair        factor: "he–he", "she–she", "they–they", "he–she", "she–he"
#   pair_match          factor: "match", "mismatch" (pronoun 2 = pronoun 1 or not)
#   pronoun_2_c, mismatch_c   added by pronoun_2_rows() for the pronoun-2 models
#   reading_speed       mean log RT (in-window words; Maze: chosen correctly on the first
#                       try) on the critical passage before pronoun 1; reading_speed_words:
#                       how many words. speed_c (added by maze_rows / spr_rows):
#                       reading_speed centered within the fitted data
#   rt, log_rt          Maze: first-choice time at the pronoun, ms, as recorded.
#                       SPR: arithmetic mean RT over the four region words, ms
#   rt_in_window        Maze: rt within the analysis RT window (180-5000 ms by default).
#                       SPR: every one of the four region words is within it
#   word_position, word, word_length   Maze only: 0, the word shown, its length
#   maze_correct        Maze only: chose the correct word on the first try
#   Filter in the model script, e.g. subset(rt_in_window & maze_correct).
#
# cloze: one row per session (nonsense completions already excluded)
#   item                cloze item, prefixed with the study
#   first_target_pronoun  factor: "he" (reference), "she", "they", "hedged", "none":
#                       first pronoun referring to the target office-holder
#                       (2020: vice president; 2024: president)
#   has_target_pronoun  TRUE if there is one
#   first_is_she        1 = she, 0 = he; NA if the first target pronoun is neither
#   first_is_they       1 = they, 0 = she or he; NA otherwise
#   coref_she, coref_he, coref_they, coref_hedge:   a pronoun of that kind refers to
#                       the target office-holder (anywhere; several can be TRUE)
#   coref_other_*       same, for the holder of the other office
#   has_female_candidate_name (Harris), has_male_candidate_name (2020 Pence, 2024 Trump),
#   has_other_candidate_name (2020 Biden/Trump), has_target_office_np, has_other_office_np,
#   has_generic_np      references anywhere in the completion (see DATA.md)
#   cloze_code          first referring expression of any kind
#
# expectations: one row per session (sessions with all sliders at 0 excluded)
#   expect_prob_dem     slider_dem / (slider_dem + slider_rep + slider_other)
#   prob_dem_two_party  slider_dem / (slider_dem + slider_rep)
#   slider_dem, slider_rep, slider_other   raw slider values (0-100)
#
# recall: one row per Maze/SPR session that answered the recall question
#   item                the reading trial's sentence-1 item
#   pronoun_1, pronoun_2, pronoun_pair   as for the reading datasets
#   recall              factor: "female candidate", "male candidate", "Writer is unsure",
#                       "I don't remember"
#   recall_response     the answer as given (candidate names)

# The tidyverse packages this code uses, loaded individually: the full
# tidyverse meta-package can't be installed on Engaging (no fontconfig /
# freetype headers for its font dependencies).
library(dplyr)
library(tidyr)
library(readr)
library(purrr)
library(stringr)
library(tibble)
library(brms)

# Settings shared by every fit. Each study (2020, 2024) is fitted separately.
fit_settings <- list(
  chains = 4,
  cores = 4,                         # chains run in parallel
  iter = 2000,                       # per chain, including warmup
  warmup = 1000,
  control = list(adapt_delta = 0.95),
  backend = "cmdstanr",
  seed = 2026
)
studies_to_fit <- c("2020", "2024")

# Priors ---------------------------------------------------------------------

# RT outcomes: lognormal for Maze and SPR (decided 2026-11-06, replacing the
# ex-Gaussian for Maze and the shifted lognormal for SPR), with the reader's
# speed as a predictor. mu is the mean of log RT, so effects are on the log
# scale (0.1 = about 10% slower); sigma is the SD of log RT. Effects in ms
# come from the model's expected RTs (see round_estimates() in
# model_summaries.R). A plain lognormal has no floor, so check the fast end
# with a posterior predictive check; shifted_lognormal() is the alternative.
# Values from the in-window data (2026-11-09; lm of log RT on speed_c):
# mean log RT Maze 7.02-7.11, SPR 6.12-6.24; slope on speed_c 0.85-0.96;
# residual SD Maze 0.41-0.45, SPR 0.23-0.25. Speed explains ~20% of the
# variance in log Maze RT and ~70% in log SPR region RT.
lognormal_priors <- function(intercept_mean) {
  c(
    set_prior(sprintf("normal(%.1f, 0.5)", intercept_mean), class = "Intercept"),
    set_prior("normal(0, 0.5)", class = "b"),
    set_prior("normal(1, 0.5)", class = "b", coef = "speed_c"),
    set_prior("normal(0, 0.5)", class = "sd"),
    set_prior("lkj(1)", class = "cor"),
    set_prior("normal(0, 0.5)", class = "sigma")
  )
}
maze_priors <- lognormal_priors(intercept_mean = 7.0)
spr_priors <- lognormal_priors(intercept_mean = 6.2)

# Starting values for the lognormal RT models, on the scale of the data. With
# Stan's default random inits (-2 to 2) a chain can start far from the
# posterior and never reach it, its step size collapsed (seen 2026-10-09 with
# the earlier RT families). So the intercept and sigma start at the mean and
# SD of log RT, and every effect (fixed_effects, without round_c's
# interactions spelled out, e.g. "pronoun_1 * round_c + speed_c") at 0. The
# random-effect parameters keep the default random inits, so chains still
# start at different points.
lognormal_inits <- function(fixed_effects) {
  function(df) {
    n_effects <- ncol(model.matrix(reformulate(fixed_effects), df)) - 1
    list(Intercept = mean(log(df$rt)), sigma = sd(log(df$rt)), b = rep(0, n_effects))
  }
}

# For a model with uncorrelated random effects (`||`): there are no
# correlation parameters, so validate_prior would reject the lkj prior.
without_correlations <- function(priors) {
  if (!"cor" %in% priors$class) stop("These priors have no correlation prior to drop")
  priors[priors$class != "cor", ]
}

# For a reading model without the reading-speed covariate: validate_prior
# would reject the prior on speed_c.
without_speed <- function(priors) {
  if (!"speed_c" %in% priors$coef) stop("These priors have no speed_c prior to drop")
  priors[priors$coef != "speed_c", ]
}

# Logistic / multinomial outcomes (logit scale).
logit_priors <- c(
  set_prior("normal(0, 1)", class = "Intercept"),
  set_prior("normal(0, 1)", class = "b"),
  set_prior("normal(0, 1)", class = "sd"),
  set_prior("lkj(1)", class = "cor")
)
# For the categorical family each non-reference category has its own linear
# predictor (mushe, muthey, muhedged), so the priors are set per category.
categorical_priors <- function(categories) {
  map(categories, \(category) {
    dpar <- paste0("mu", category)
    c(
      set_prior("normal(0, 1)", class = "Intercept", dpar = dpar),
      set_prior("normal(0, 1)", class = "b", dpar = dpar),
      set_prior("normal(0, 1)", class = "sd", dpar = dpar)
    )
  }) |>
    reduce(c) |>
    c(set_prior("lkj(1)", class = "cor"))
}

# Row filters (applied before fitting) ----------------------------------------

# Reading rows also get speed_c: reading_speed centered within the fitted data
# (one study, after every other row filter), so the intercept and condition
# effects are for a reader of average (log) speed.
with_speed_c <- function(df) {
  if (anyNA(df$reading_speed)) stop("Missing reading_speed for some sessions")
  mutate(df, speed_c = reading_speed - mean(reading_speed))
}
maze_rows <- function(df) with_speed_c(filter(df, rt_in_window, maze_correct))
spr_rows <- function(df) with_speed_c(filter(df, rt_in_window))

# Pronoun 2 as a 2 x 2 (decided 2026-10-09): he/she second pronoun x
# match/mismatch, with they-they dropped ("they" only occurs in matching
# pairs). Both centered like round_c: pronoun_2_c she = +0.5, he = -0.5;
# mismatch_c mismatch = +0.5, match = -0.5.
pronoun_2_rows <- function(df) {
  out <- df |>
    filter(pronoun_2 != "they") |>
    mutate(pronoun_2_c = case_when(pronoun_2 == "she" ~ 0.5, pronoun_2 == "he" ~ -0.5),
           mismatch_c = case_when(pair_match == "mismatch" ~ 0.5, pair_match == "match" ~ -0.5))
  if (anyNA(out$pronoun_2_c) || anyNA(out$mismatch_c)) stop("Unexpected pronoun_2 or pair_match values")
  out
}

# Pre-election sessions with the participant's own expectation (decided
# 2026-11-19, supplement). P(female candidate wins) is expect_prob_dem: Harris
# is the Democratic candidate in both studies (2020: she becomes VP exactly
# when Biden wins). In units of 10 percentage points, so slopes are on a scale
# the normal(0, 1) / normal(0, 0.5) priors don't dominate (glm slopes on
# these data: about 1 log-odds per 10 points).
#   p_female_10    (P - 0.5) * 10: 0 = even odds, so the intercept is at P = .5
#   p_distance_10  |P - 0.5| * 10: 0 = even odds, 5 = certain
# Sessions with all sliders at 0 have no P and are dropped (2020 pre: 2 cloze, 2 Maze).
pre_election_with_expectation <- function(df) {
  out <- df |>
    filter(round == "pre", !is.na(expect_prob_dem)) |>
    mutate(p_female_10 = (expect_prob_dem - 0.5) * 10, p_distance_10 = abs(expect_prob_dem - 0.5) * 10)
  if (nrow(out) == 0) stop("No pre-election rows with an expectation")
  out
}

# Pronoun 2 coded by both pronouns (decided 2026-11-19, review M6): the same
# four cells as pronoun_2_rows() (they-they dropped), with each term meaning
# what it says. pronoun_1_c: she = +0.5, he = -0.5 (carryover from the first
# pronoun); pronoun_2_c: she = +0.5, he = -0.5; their interaction is the
# match/mismatch contrast. In the pronoun_2_c x mismatch_c coding the
# interaction term is the pronoun-1 effect in disguise:
# (he-he + he-she) - (she-she + she-he).
pronoun_pair_rows <- function(df) {
  out <- df |>
    filter(pronoun_2 != "they") |>
    mutate(pronoun_1_c = case_when(pronoun_1 == "she" ~ 0.5, pronoun_1 == "he" ~ -0.5),
           pronoun_2_c = case_when(pronoun_2 == "she" ~ 0.5, pronoun_2 == "he" ~ -0.5))
  if (anyNA(out$pronoun_1_c) || anyNA(out$pronoun_2_c)) stop("Unexpected pronoun_1 or pronoun_2 values")
  out
}

# With +/-0.5 codes the pronoun_1_c:pronoun_2_c column is +/-0.25, and its
# coefficient is twice the mismatch - match difference. normal(0, 1) on it
# (and on its round interaction) is the normal(0, 0.5) that mismatch_c had.
pronoun_pair_priors <- function(priors) {
  c(priors,
    set_prior("normal(0, 1)", class = "b", coef = "pronoun_1_c:pronoun_2_c"),
    set_prior("normal(0, 1)", class = "b", coef = "pronoun_1_c:pronoun_2_c:round_c"))
}

# Specs ------------------------------------------------------------------------
# Maximal random effects by item. Back off if a model doesn't fit well.

model_specs <- list(
  maze_pronoun_1 = list(
    data = "maze_pronoun_1",
    rows = maze_rows,
    formula = bf(rt ~ pronoun_1 * round_c + speed_c + (pronoun_1 * round_c | item)),
    family = lognormal(),
    prior = maze_priors,
    init = lognormal_inits("pronoun_1 * round_c + speed_c")
  ),
  # 2 x 2 x 2 without they-they (see pronoun_2_rows). Uncorrelated item
  # random effects (backed off 2026-10-09 for the ex-Gaussian Maze model: the
  # maximal model had 21 divergent transitions for Maze 2020); Maze and SPR,
  # both studies, keep the same structure so they can be compared.
  maze_pronoun_2 = list(
    data = "maze_pronoun_2",
    rows = \(df) maze_rows(pronoun_2_rows(df)),
    formula = bf(rt ~ pronoun_2_c * mismatch_c * round_c + speed_c + (pronoun_2_c * mismatch_c * round_c || item)),
    family = lognormal(),
    prior = without_correlations(maze_priors),
    init = lognormal_inits("pronoun_2_c * mismatch_c * round_c + speed_c")
  ),
  spr_pronoun_1 = list(
    data = "spr_pronoun_1",
    rows = spr_rows,
    formula = bf(rt ~ pronoun_1 * round_c + speed_c + (pronoun_1 * round_c | item)),
    family = lognormal(),
    prior = spr_priors,
    init = lognormal_inits("pronoun_1 * round_c + speed_c")
  ),
  spr_pronoun_2 = list(
    data = "spr_pronoun_2",
    rows = \(df) spr_rows(pronoun_2_rows(df)),
    formula = bf(rt ~ pronoun_2_c * mismatch_c * round_c + speed_c + (pronoun_2_c * mismatch_c * round_c || item)),
    family = lognormal(),
    prior = without_correlations(spr_priors),
    init = lognormal_inits("pronoun_2_c * mismatch_c * round_c + speed_c")
  ),
  # Pronoun 2, coded by pronoun 1 x pronoun 2 (see pronoun_pair_rows()). Same
  # rows, random effects and family as maze_pronoun_2 / spr_pronoun_2, which
  # stay until the manuscript is moved over to these.
  maze_pronoun_pair = list(
    data = "maze_pronoun_2",
    rows = \(df) maze_rows(pronoun_pair_rows(df)),
    formula = bf(rt ~ pronoun_1_c * pronoun_2_c * round_c + speed_c + (pronoun_1_c * pronoun_2_c * round_c || item)),
    family = lognormal(),
    prior = pronoun_pair_priors(without_correlations(maze_priors)),
    init = lognormal_inits("pronoun_1_c * pronoun_2_c * round_c + speed_c")
  ),
  spr_pronoun_pair = list(
    data = "spr_pronoun_2",
    rows = \(df) spr_rows(pronoun_pair_rows(df)),
    formula = bf(rt ~ pronoun_1_c * pronoun_2_c * round_c + speed_c + (pronoun_1_c * pronoun_2_c * round_c || item)),
    family = lognormal(),
    prior = pronoun_pair_priors(without_correlations(spr_priors)),
    init = lognormal_inits("pronoun_1_c * pronoun_2_c * round_c + speed_c")
  ),
  # Robustness (supplement): pronoun 1 without the reading-speed covariate.
  # speed_c was added after data collection (2026-10-09); these show what the
  # results look like without it. Same rows (maze_rows / spr_rows also add
  # speed_c, which these formulas don't use).
  maze_pronoun_1_no_speed = list(
    data = "maze_pronoun_1",
    rows = maze_rows,
    formula = bf(rt ~ pronoun_1 * round_c + (pronoun_1 * round_c | item)),
    family = lognormal(),
    prior = without_speed(maze_priors),
    init = lognormal_inits("pronoun_1 * round_c")
  ),
  spr_pronoun_1_no_speed = list(
    data = "spr_pronoun_1",
    rows = spr_rows,
    formula = bf(rt ~ pronoun_1 * round_c + (pronoun_1 * round_c | item)),
    family = lognormal(),
    prior = without_speed(spr_priors),
    init = lognormal_inits("pronoun_1 * round_c")
  ),
  # Pre-election only, with the participant's own expectation (supplement;
  # see pre_election_with_expectation()). Model names must end in
  # "_by_expectation" or "_by_uncertainty" (see is_pre_election_model() in
  # model_summaries.R): they have no round term.
  # she vs he: the intercept is the log-odds of she at P(female) = .5.
  cloze_she_by_expectation = list(
    data = "cloze",
    rows = \(df) pre_election_with_expectation(filter(df, !is.na(first_is_she))),
    formula = bf(first_is_she ~ p_female_10 + (p_female_10 | item)),
    family = bernoulli(),
    prior = logit_priors
  ),
  # they vs she or he, by how far the participant's expectation is from even odds.
  cloze_they_by_uncertainty = list(
    data = "cloze",
    rows = \(df) pre_election_with_expectation(filter(df, !is.na(first_is_they))),
    formula = bf(first_is_they ~ p_distance_10 + (p_distance_10 | item)),
    family = bernoulli(),
    prior = logit_priors
  ),
  # Reading time at pronoun 1 by the participant's expectation. The pre-election
  # filter comes before maze_rows / spr_rows, so speed_c is centered within
  # the fitted (pre-election) data.
  maze_pronoun_1_by_expectation = list(
    data = "maze_pronoun_1",
    rows = \(df) maze_rows(pre_election_with_expectation(df)),
    formula = bf(rt ~ pronoun_1 * p_female_10 + speed_c + (pronoun_1 * p_female_10 | item)),
    family = lognormal(),
    prior = maze_priors,
    init = lognormal_inits("pronoun_1 * p_female_10 + speed_c")
  ),
  spr_pronoun_1_by_expectation = list(
    data = "spr_pronoun_1",
    rows = \(df) spr_rows(pre_election_with_expectation(df)),
    formula = bf(rt ~ pronoun_1 * p_female_10 + speed_c + (pronoun_1 * p_female_10 | item)),
    family = lognormal(),
    prior = spr_priors,
    init = lognormal_inits("pronoun_1 * p_female_10 + speed_c")
  ),
  # Among completions whose first target pronoun is she or he.
  cloze_she_vs_he = list(
    data = "cloze",
    rows = \(df) filter(df, !is.na(first_is_she)),
    formula = bf(first_is_she ~ round_c + (round_c | item)),
    family = bernoulli(),
    prior = logit_priors
  ),
  # Among completions whose first target pronoun is they, she or he.
  cloze_they_vs_gendered = list(
    data = "cloze",
    rows = \(df) filter(df, !is.na(first_is_they)),
    formula = bf(first_is_they ~ round_c + (round_c | item)),
    family = bernoulli(),
    prior = logit_priors
  ),
  # Among completions with a target pronoun: he (reference), she, they,
  # hedged ("both"). Hedged is very rare (0 in 2020 post, 1 in 2024 post).
  cloze_multinomial = list(
    data = "cloze",
    rows = \(df) filter(df, has_target_pronoun) |> mutate(first_target_pronoun = droplevels(first_target_pronoun)),
    formula = bf(first_target_pronoun ~ round_c + (round_c | item)),
    family = categorical(),
    prior = categorical_priors(c("she", "they", "hedged"))
  ),
  # Robustness for cloze_multinomial (supplement): the same model adjusted
  # for party affiliation, because the 2020 post-election sample differs in
  # who produces pronouns. Party rather than candidate preference: party
  # shares are stable across rounds, but 2020 post-election preference is not
  # (Republicans preferring Biden/Harris 16% pre vs 33% post). Party is a
  # covariate (Democrat = reference); round estimates average over the
  # sample's party mix (see `covariates` in model_summaries.R). The normal(0, 1)
  # prior shrinks near-separated party cells (2020 pre: Republicans 0 she).
  cloze_multinomial_party = list(
    data = "cloze",
    rows = \(df) filter(df, has_target_pronoun) |> mutate(first_target_pronoun = droplevels(first_target_pronoun)),
    formula = bf(first_target_pronoun ~ round_c + party + (round_c | item)),
    family = categorical(),
    prior = categorical_priors(c("she", "they", "hedged"))
  )
)
