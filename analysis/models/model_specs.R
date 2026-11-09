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
#   reading_speed       mean log RT (in-window words) on the critical passage before
#                       pronoun 1; reading_speed_words: how many words. speed_c (SPR
#                       models): reading_speed centered within the fitted data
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

# RT outcomes (raw ms, ex-Gaussian). brms's exgaussian(): mu = the mean RT
# (Gaussian mean + tail mean), sigma = SD of the Gaussian part, beta = mean
# of the exponential tail. Effects (b) are on mu, in ms.
# Values chosen 2026-10-07 from all critical-sentence words (in-window; Maze
# correct on first try). An ex-Gaussian fit gives Maze: mean 1086, Gaussian
# SD 98, tail mean 484 (per-session tails 231-589, 10th-90th pct); SPR: mean
# 543, Gaussian SD 55, tail mean 280 (per-session 48-252). RT SD: Maze 521,
# SPR 377. The intercept, effects and random-effect SDs share one prior SD
# per task.
# The tail (beta) varies by condition x round (decided 2026-10-09: with one
# shared beta, the Maze model means sat far from some observed cell means,
# e.g. 2024 he-she post: observed ~2300 ms, model ~1730 ms). beta has a log
# link, so its intercept and effects are on the log scale: intercept
# normal(log(tail_mean), 0.5) (about the old normal(500, 250) for Maze), and
# effects normal(0, 1), only mildly regularizing (a condition can scale the
# tail by up to about 7x). brms's default intercept prior, normal(1.7, 1.3),
# puts the tail near 5 ms, so beta always gets explicit priors here.
rt_priors <- function(intercept_mean, prior_sd, tail_mean, sigma_sd) {
  c(
    set_prior(sprintf("normal(%d, %d)", intercept_mean, prior_sd), class = "Intercept"),
    set_prior(sprintf("normal(0, %d)", prior_sd), class = "b"),
    set_prior(sprintf("normal(0, %d)", prior_sd), class = "sd"),
    set_prior("lkj(1)", class = "cor"),
    set_prior(sprintf("normal(%.2f, 0.5)", log(tail_mean)), class = "Intercept", dpar = "beta"),
    set_prior("normal(0, 1)", class = "b", dpar = "beta"),
    set_prior(sprintf("normal(0, %d)", sigma_sd), class = "sigma")
  )
}
# At the pronoun itself Maze RTs run higher (2026-10-08 fits: mean 1298-1404,
# tail 699-782), still within about 1 prior SD; kept the all-word priors on
# purpose and let the data move the estimates.
maze_priors <- rt_priors(intercept_mean = 1000, prior_sd = 500, tail_mean = 500, sigma_sd = 200)
# SPR: shifted lognormal with reading speed as a predictor (decided
# 2026-10-09; replaces ex-Gaussian on raw ms). Each session reads one
# critical trial, so between-reader speed is most of the noise: log speed on
# the passage before pronoun 1 explains ~70% of the variance in log region
# RT, the conditions ~3%. Speed is multiplicative, so the outcome is on the
# log scale: mu = log(RT - ndt), effects are log-scale (0.1 = about 10%
# slower), ndt = the shift (ms). Values from the region RTs (in window,
# 2026-10-09): RT 202-1066 ms (min to 95th pct), median 452-493;
# log(RT - 150) intercept 5.74, residual SD 0.34, slope on log speed 1.35.
spr_priors <- c(
  set_prior("normal(5.8, 0.5)", class = "Intercept"),
  set_prior("normal(0, 0.5)", class = "b"),
  set_prior("normal(1, 0.5)", class = "b", coef = "speed_c"),
  set_prior("normal(0, 0.5)", class = "sd"),
  set_prior("lkj(1)", class = "cor"),
  set_prior("normal(0, 0.5)", class = "sigma"),
  set_prior("normal(150, 75)", class = "ndt")
)

# Starting values for ex-Gaussian RT models, on the scale of the data (ms).
# With Stan's default random inits (-2 to 2) a chain can start far from the
# posterior and never reach it, its step size collapsed (2026-10-09 local
# fits: Maze 2024 chains stuck at intercept ~1 ms; with beta varying by
# condition, Maze and SPR pronoun_1 2020 chains stuck with beta effects of
# +-1.3 to 1.8 on the log scale; R-hat 1.6). So the intercepts of mu and beta
# (log scale) and sigma start at data-scale values, and the beta effects at 0
# (the same tail in every condition). Every other parameter keeps the default
# random init, so chains still start at different points.
# `condition` is the model's condition variable (beta ~ condition * round_c).
rt_inits <- function(condition) {
  function(df) {
    rt_sd <- sd(df$rt)
    n_beta_effects <- ncol(model.matrix(reformulate(str_c(condition, " * round_c")), df)) - 1
    list(Intercept = mean(df$rt), sigma = rt_sd / 4,
         Intercept_beta = log(rt_sd / 2), b_beta = rep(0, n_beta_effects))
  }
}

# Starting values for the shifted-lognormal SPR models, for the same reason
# as rt_inits: ndt at half the fastest RT, the intercept and sigma from
# log(RT - ndt), and every effect (fixed_effects, without round_c's
# interactions spelled out, e.g. "pronoun_1 * round_c + speed_c") at 0.
lognormal_inits <- function(fixed_effects) {
  function(df) {
    ndt <- min(df$rt) / 2
    n_effects <- ncol(model.matrix(reformulate(fixed_effects), df)) - 1
    list(ndt = ndt, Intercept = mean(log(df$rt - ndt)), sigma = sd(log(df$rt - ndt)), b = rep(0, n_effects))
  }
}

# For a model with uncorrelated random effects (`||`): there are no
# correlation parameters, so validate_prior would reject the lkj prior.
without_correlations <- function(priors) {
  if (!"cor" %in% priors$class) stop("These priors have no correlation prior to drop")
  priors[priors$class != "cor", ]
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

maze_rows <- function(df) filter(df, rt_in_window, maze_correct)
# SPR rows also get speed_c: reading_speed centered within the fitted data
# (one study), so the intercept and condition effects are for an average reader.
spr_rows <- function(df) {
  out <- df |>
    filter(rt_in_window) |>
    mutate(speed_c = reading_speed - mean(reading_speed))
  if (anyNA(out$speed_c)) stop("Missing reading_speed for some SPR sessions")
  out
}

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

# Specs ------------------------------------------------------------------------
# Maximal random effects by item. Back off if a model doesn't fit well.

model_specs <- list(
  maze_pronoun_1 = list(
    data = "maze_pronoun_1",
    rows = maze_rows,
    formula = bf(rt ~ pronoun_1 * round_c + (pronoun_1 * round_c | item), beta ~ pronoun_1 * round_c),
    family = exgaussian(),
    prior = maze_priors,
    init = rt_inits("pronoun_1")
  ),
  # 2 x 2 x 2 without they-they (see pronoun_2_rows). Uncorrelated item
  # random effects (backed off 2026-10-09): the maximal model had 21
  # divergent transitions for Maze 2020 (the other three fits were clean);
  # Maze and SPR, both studies, keep the same structure so they can be
  # compared. (The earlier 5-level pronoun_pair model also needed this for
  # Maze: up to 30 divergent transitions, tail ESS 79.)
  maze_pronoun_2 = list(
    data = "maze_pronoun_2",
    rows = \(df) pronoun_2_rows(maze_rows(df)),
    formula = bf(rt ~ pronoun_2_c * mismatch_c * round_c + (pronoun_2_c * mismatch_c * round_c || item),
                 beta ~ pronoun_2_c * mismatch_c * round_c),
    family = exgaussian(),
    prior = without_correlations(maze_priors),
    init = rt_inits("pronoun_2_c * mismatch_c")
  ),
  spr_pronoun_1 = list(
    data = "spr_pronoun_1",
    rows = spr_rows,
    formula = bf(rt ~ pronoun_1 * round_c + speed_c + (pronoun_1 * round_c | item)),
    family = shifted_lognormal(),
    prior = spr_priors,
    init = lognormal_inits("pronoun_1 * round_c + speed_c")
  ),
  spr_pronoun_2 = list(
    data = "spr_pronoun_2",
    rows = \(df) spr_rows(pronoun_2_rows(df)),
    formula = bf(rt ~ pronoun_2_c * mismatch_c * round_c + speed_c + (pronoun_2_c * mismatch_c * round_c || item)),
    family = shifted_lognormal(),
    prior = without_correlations(spr_priors),
    init = lognormal_inits("pronoun_2_c * mismatch_c * round_c + speed_c")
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
  )
)

# TODO (Veronica): add versions with gender / politics (party, preference) as predictors.
