# Summaries of fitted models: coefficients, estimates before and after the
# election, and plots of model predictions. Used by model_results.Rmd.

library(dplyr)
library(tidyr)
library(stringr)
library(purrr)
library(ggplot2)

# Draws ------------------------------------------------------------------------
# A "draws" tibble has one row per posterior draw per cell: `.draw`, `round`,
# `term` (a condition, or a contrast between conditions), `value`, and for
# categorical models `.category`.

# Each condition minus the reference condition, within each draw and round
# (and category). Terms are labelled "<condition> vs. <reference>".
contrast_draws <- function(cells, reference) {
  if (!reference %in% cells$term) stop("The reference condition '", reference, "' is not among the conditions")
  reference_values <- cells |>
    filter(term == reference) |>
    select(-term, reference_value = value)
  cells |>
    filter(term != reference) |>
    inner_join(reference_values, by = setdiff(names(cells), c("term", "value")), relationship = "many-to-one", unmatched = "error") |>
    mutate(term = str_c(term, " vs. ", reference), value = value - reference_value) |>
    select(-reference_value)
}

# Adds, for every term, the change from before to after the election
# (round "post - pre") within each draw. For a contrast this is the
# round_c interaction; for the reference condition, the round_c effect.
with_round_change <- function(draws) {
  wide <- draws |> pivot_wider(names_from = round, values_from = value)
  if (!all(c("pre", "post") %in% names(wide)) || anyNA(wide$pre) || anyNA(wide$post)) {
    stop("Every term needs draws for both pre and post")
  }
  change <- wide |>
    mutate(round = "post - pre", value = post - pre) |>
    select(-pre, -post)
  bind_rows(draws, change)
}

# For models with centered (-/+0.5) conditions: each effect, from the draws of
# every condition cell (within each draw and round). An effect is the
# contrast of the cells that its coefficient is under this coding: the
# Intercept is the mean of the cells, a main effect the mean difference between
# its two levels, a two-way interaction the difference of the differences, and
# so on. On the linear-predictor scale this gives the brms coefficients at
# round_c = -/+0.5; on the response scale (epred), the same contrasts in ms.
# `cell_values`: one row per cell, its `term` label and centered condition values.
centered_effect_draws <- function(cells, cell_values) {
  conditions <- setdiff(names(cell_values), "term")
  is_full_factorial <- all(unlist(cell_values[conditions]) %in% c(-0.5, 0.5)) &&
    nrow(distinct(cell_values[conditions])) == 2^length(conditions) && nrow(cell_values) == 2^length(conditions)
  if (!is_full_factorial) stop("Expected one cell for every combination of -0.5 and 0.5 of: ", str_flatten_comma(conditions))

  effects <- c(list(character(0)), unlist(map(seq_along(conditions), \(size) combn(conditions, size, simplify = FALSE)),
                                          recursive = FALSE))
  map(effects, \(effect) {
    signs <- reduce(map(effect, \(condition) 2 * cell_values[[condition]]), `*`, .init = rep(1, nrow(cell_values)))
    weights <- tibble(term = cell_values$term, weight = signs / 2^(length(conditions) - length(effect)))
    cells |>
      inner_join(weights, by = "term", relationship = "many-to-one", unmatched = "error") |>
      summarise(value = sum(weight * value), .by = c(.draw, round)) |>
      mutate(term = if (length(effect) == 0) "Intercept" else str_flatten(effect, ":"))
  }) |>
    list_rbind() |>
    select(.draw, round, term, value)
}

# Each term pooled over the two rounds: the mean of its pre and post values
# within each draw. On the log scale this is the term's coefficient (with
# round_c centered); in ms, the mean of the pre and post differences.
pooled_over_rounds <- function(draws) {
  draws |>
    filter(round %in% c("pre", "post")) |>
    summarise(value = mean(value), .by = c(.draw, any_of(".category"), term)) |>
    mutate(round = "pre and post")
}

round_levels <- c("pre", "post", "post - pre", "pre and post")

# Posterior mean and 95% quantile interval for each term x round (x category),
# with the column names the paper helpers expect (Estimate, lower, upper).
summarise_estimates <- function(draws) {
  draws |>
    mutate(round = factor(round, levels = round_levels), term = factor(term, levels = unique(term))) |>
    summarise(Estimate = mean(value), lower = quantile(value, 0.025, names = FALSE), upper = quantile(value, 0.975, names = FALSE),
              .by = c(any_of(".category"), term, round)) |>
    arrange(across(any_of(".category")), term, round) |>
    mutate(term = as.character(term))
}

# A label for each condition cell (row of `conditions`, the condition columns
# only): a single factor's level; the pronoun pair for the centered pronoun-2
# coding (see pronoun_2_rows() in model_specs.R) and the pronoun-1 x pronoun-2
# coding (pronoun_pair_rows()); "overall" with no condition.
cell_labels <- function(conditions) {
  if (ncol(conditions) == 0) return(rep("overall", nrow(conditions)))
  if (ncol(conditions) == 1 && is.factor(conditions[[1]])) return(as.character(conditions[[1]]))
  if (setequal(names(conditions), c("pronoun_2_c", "mismatch_c"))) {
    pronoun_2 <- if_else(conditions$pronoun_2_c == 0.5, "she", "he")
    other <- if_else(pronoun_2 == "she", "he", "she")
    pronoun_1 <- if_else(conditions$mismatch_c == 0.5, other, pronoun_2)
    return(str_c(pronoun_1, "–", pronoun_2))
  }
  if (setequal(names(conditions), c("pronoun_1_c", "pronoun_2_c"))) {
    she_or_he <- \(x) if_else(x == 0.5, "she", "he")
    return(str_c(she_or_he(conditions$pronoun_1_c), "–", she_or_he(conditions$pronoun_2_c)))
  }
  stop("Don't know how to label cells of: ", str_flatten_comma(names(conditions)))
}

# From a fitted model ----------------------------------------------------------

# Covariates: speed_c (reading speed, centered, in the reading models) and
# party (participant's party, a factor, in the party-adjusted cloze model).
# Not conditions: cell draws average over the sessions' values in the data
# (see cell_draws()), so pre and post are compared at the same covariate mix.
# For speed_c (centered) that is the same as holding it at 0 on the
# linear-predictor scale; for party it is the fitted sample's party mix.
covariates <- c("speed_c", "party")

# The model's condition variables besides round_c and covariates: one factor
# (pronoun_1), centered numeric columns (pronoun_2_c, mismatch_c), or none (cloze).
condition_variables <- function(fit) {
  response <- all.vars(fit$formula$formula[[2]])
  groups <- unique(fit$ranef$group)
  setdiff(names(fit$data), c(response, groups, "round_c", covariates))
}

# The condition cells in the data, sorted (factor-level order) with their labels.
condition_cells <- function(fit) {
  conditions <- condition_variables(fit)
  cells <- distinct(fit$data[conditions]) |> arrange(across(everything()))
  mutate(cells, term = cell_labels(cells))
}

# Population-level draws (item random effects left out) for every condition x
# round in the data. type = "linpred": the linear predictor (mean log RT for
# lognormal models, log-odds for logistic models, log-odds vs. the reference
# category for categorical models); "epred": the expected value of the
# response (ms, probability, category probabilities).
# With covariates (reading speed), each cell's draw is the average over the
# fitted data's readers, each given that cell's conditions. So expected RTs in
# ms are for the sample of readers, comparable to observed cell means. The
# covariates are centered within the fitted data, so on the linear-predictor
# scale this is the same as holding them at 0.
cell_draws <- function(fit, type = c("linpred", "epred")) {
  type <- match.arg(type)
  if (!setequal(fit$data$round_c, c(-0.5, 0.5))) stop("Expected round_c to be -0.5 (pre) and 0.5 (post)")
  grid <- cross_join(condition_cells(fit), tibble(round_c = c(-0.5, 0.5)))
  model_covariates <- intersect(covariates, names(fit$data))
  readers <- if (length(model_covariates) == 0) tibble(.rows = 1) else as_tibble(fit$data[model_covariates])

  add_draws <- if (type == "linpred") tidybayes::add_linpred_draws else tidybayes::add_epred_draws
  draws <- map(seq_len(nrow(grid)), \(cell) {
    add_draws(cross_join(grid[cell, ], readers), fit, re_formula = NA, value = "value") |>
      ungroup() |>
      summarise(value = mean(value), .by = c(.draw, any_of(".category"), term, round_c))
  }) |>
    list_rbind() |>
    mutate(round = if_else(round_c == -0.5, "pre", "post"))
  if (".category" %in% names(draws)) draws <- name_categories(draws, fit, type)
  select(draws, .draw, any_of(".category"), round, term, value)
}

# For categorical models, add_linpred_draws numbers the non-reference
# categories (1 = the second response level, ...); epred draws already carry
# the category names.
name_categories <- function(draws, fit, type) {
  categories <- fit$formula$family$cats
  if (type == "epred") return(mutate(draws, .category = as.character(.category)))
  non_reference <- categories[-1]
  if (nlevels(draws$.category) != length(non_reference)) {
    stop("Expected ", length(non_reference), " linear predictors (", str_flatten_comma(non_reference),
         "), got ", nlevels(draws$.category))
  }
  mutate(draws, .category = str_c(non_reference[as.integer(as.character(.category))], " vs. ", categories[1]))
}

# Fixed-effect coefficients: posterior mean and 95% quantile interval, in the
# format of the kid-tangrams save_summary() (Term, Estimate, lower, upper).
coef_summary <- function(fit) {
  posterior::as_draws_df(fit, variable = "^b_", regex = TRUE) |>
    posterior::summarise_draws(Estimate = mean,
                               lower = ~ quantile(.x, 0.025, names = FALSE),
                               upper = ~ quantile(.x, 0.975, names = FALSE)) |>
    transmute(Term = str_remove(variable, "^b_"), Estimate, lower, upper)
}

# Estimates and 95% CrIs before and after the election, and the change
# (post - pre). type = "linpred": on the linear-predictor scale (log RT,
# log-odds); "epred": on the response scale (ms for RT models), averaged over
# readers' speeds (see cell_draws()). With a factor condition: each condition,
# and each condition vs. the reference (the first factor level). With
# centered numeric conditions: each effect (see centered_effect_draws()).
# Each term pooled over pre and post (see pooled_over_rounds()) comes after
# all the other rows, so adding it left the earlier rows' numbers unchanged.
round_estimates <- function(fit, type = c("linpred", "epred")) {
  type <- match.arg(type)
  conditions <- condition_variables(fit)
  cells <- cell_draws(fit, type)
  draws <- if (length(conditions) == 0) {
    cells
  } else if (length(conditions) == 1 && is.factor(fit$data[[conditions]])) {
    bind_rows(cells, contrast_draws(cells, reference = levels(fit$data[[conditions]])[1]))
  } else if (all(map_lgl(fit$data[conditions], is.numeric))) {
    centered_effect_draws(cells, condition_cells(fit))
  } else {
    stop("Don't know how to summarise conditions: ", str_flatten_comma(conditions))
  }
  estimates <- bind_rows(
    draws |> with_round_change() |> summarise_estimates(),
    draws |> pooled_over_rounds() |> summarise_estimates()
  )
  is_categorical <- ".category" %in% names(draws)
  if (type == "linpred" && is_categorical && all(c("she vs. he", "they vs. he") %in% draws$.category)) {
    # Appended after every other row, so the manuscript's row numbers for the
    # rows above stay the same.
    they_vs_she <- category_difference(draws, "they vs. he", "she vs. he", "they vs. she")
    estimates <- bind_rows(estimates, summarise_estimates(bind_rows(with_round_change(they_vs_she),
                                                                    pooled_over_rounds(they_vs_she))))
  }
  if (setequal(conditions, c("pronoun_2_c", "mismatch_c"))) {
    # Pronoun 2's effect within match pairs and within mismatch pairs (a
    # nested coding of the same 2 x 2): does the second pronoun's gender
    # matter, given that it repeats / switches from the first? Appended so
    # the rows above keep their numbers.
    pronoun_2_within_pair_type <- cells |>
      pivot_wider(names_from = term, values_from = value) |>
      transmute(.draw, round,
                `she - he (pronoun 2), match` = `she–she` - `he–he`,
                `she - he (pronoun 2), mismatch` = `he–she` - `she–he`) |>
      pivot_longer(-c(.draw, round), names_to = "term", values_to = "value")
    if (anyNA(pronoun_2_within_pair_type$value)) stop("Missing pronoun-2 cells in the draws")
    estimates <- bind_rows(estimates, summarise_estimates(bind_rows(with_round_change(pronoun_2_within_pair_type),
                                                                    pooled_over_rounds(pronoun_2_within_pair_type))))
  }
  if (setequal(conditions, c("pronoun_1_c", "pronoun_2_c"))) {
    # The pronoun_1_c:pronoun_2_c effect is (match cells - mismatch cells), i.e.
    # -2 x the mismatch penalty, because the product of two +/-0.5 codes is
    # +/-0.25. Appended so the text can report the penalty itself (mean of the
    # mismatch cells - mean of the match cells); rows above keep their numbers.
    penalty <- draws |>
      filter(term == "pronoun_1_c:pronoun_2_c") |>
      mutate(term = "mismatch - match", value = -value / 2)
    # Then the penalty separately for each second pronoun, and how much
    # larger it is for she (= -2 x the pronoun_1_c effect).
    penalty_by_second <- cells |>
      pivot_wider(names_from = term, values_from = value) |>
      transmute(.draw, round,
                `mismatch - match, he second` = `she–he` - `he–he`,
                `mismatch - match, she second` = `he–she` - `she–she`,
                `she second - he second penalty` = `mismatch - match, she second` - `mismatch - match, he second`) |>
      pivot_longer(-c(.draw, round), names_to = "term", values_to = "value")
    if (anyNA(penalty_by_second$value)) stop("Missing pronoun-pair cells in the draws")
    estimates <- bind_rows(
      estimates,
      summarise_estimates(bind_rows(with_round_change(penalty), pooled_over_rounds(penalty))),
      summarise_estimates(bind_rows(with_round_change(penalty_by_second), pooled_over_rounds(penalty_by_second)))
    )
  }
  estimates
}

# For the figures: each condition cell's expected value before and after the
# election, on the response scale (ms for RT models, probability of each
# category for categorical models), with 95% intervals. Population-level and
# averaged over readers' speeds, as in round_estimates(fit, "epred").
cell_estimates <- function(fit) {
  cell_draws(fit, "epred") |>
    summarise_estimates() |>
    select(any_of(".category"), term, round, Estimate, lower, upper)
}

# For categorical models on the linear-predictor scale: the difference of two
# non-reference categories' log-odds vs. the reference, within each draw, round
# and term. (log-odds they vs. he) - (log-odds she vs. he) = log-odds they vs. she.
category_difference <- function(draws, minuend, subtrahend, label) {
  keys <- c(".draw", "round", "term")
  pick_category <- \(category, value_name) draws |> filter(.category == category) |> select(all_of(keys), !!value_name := value)
  inner_join(pick_category(minuend, "a"), pick_category(subtrahend, "b"), by = keys,
             relationship = "one-to-one", unmatched = "error") |>
    transmute(.draw, .category = label, round, term, value = a - b)
}

# Pre-election models by the participant's own expectation ------------------------

# The own-expectation predictors (model_data.R) and the values of the
# participant's own expectation at which expectation_estimates() predicts:
# own P(female candidate wins) .25 / .5 / .75, or its distance from even odds
# 0 / .25 / .5. The predictors are scaled x 10 (one unit = 10 percentage points).
own_expectation_values <- list(
  p_female_10 = tibble(own_expectation = c(0.25, 0.5, 0.75), predictor_value = (own_expectation - 0.5) * 10),
  p_distance_10 = tibble(own_expectation = c(0, 0.25, 0.5), predictor_value = own_expectation * 10)
)

# Predictions of a pre-election model at a few values of the participant's own
# expectation (own_expectation_values), on the response scale: probability for
# the cloze models (P(she | she or he), P(they)), ms for the RT models, with
# each pronoun vs. he. Population-level (item effects left out), averaged over
# the fitted data's readers' speeds as in cell_draws().
expectation_estimates <- function(fit) {
  predictor <- intersect(names(own_expectation_values), names(fit$data))
  if (length(predictor) != 1) {
    stop("Expected one own-expectation predictor (", str_flatten_comma(names(own_expectation_values)),
         "), found: ", str_flatten_comma(predictor))
  }
  conditions <- setdiff(condition_variables(fit), predictor)
  cells <- if (length(conditions) == 0) tibble(term = "overall") else {
    distinct(fit$data[conditions]) |> arrange(across(everything())) |> mutate(term = cell_labels(pick(everything())))
  }
  grid <- cross_join(cells, own_expectation_values[[predictor]]) |>
    rename(!!predictor := predictor_value)
  model_covariates <- intersect(covariates, names(fit$data))
  readers <- if (length(model_covariates) == 0) tibble(.rows = 1) else as_tibble(fit$data[model_covariates])

  draws <- map(seq_len(nrow(grid)), \(cell) {
    tidybayes::add_epred_draws(cross_join(grid[cell, ], readers), fit, re_formula = NA, value = "value") |>
      ungroup() |>
      summarise(value = mean(value), .by = c(.draw, term, own_expectation))
  }) |>
    list_rbind()
  if (length(conditions) == 1 && is.factor(fit$data[[conditions]])) {
    draws <- bind_rows(draws, contrast_draws(draws, reference = levels(fit$data[[conditions]])[1]))
  } else if (length(conditions) > 0) {
    stop("Don't know how to summarise conditions: ", str_flatten_comma(conditions))
  }
  draws |>
    mutate(term = factor(term, levels = unique(term))) |>
    summarise(Estimate = mean(value), lower = quantile(value, 0.025, names = FALSE),
              upper = quantile(value, 0.975, names = FALSE), .by = c(term, own_expectation)) |>
    arrange(term, own_expectation) |>
    mutate(term = as.character(term))
}

# Plots --------------------------------------------------------------------------

# Observed cell means, on the same scale as the "epred" draws: the mean of a
# numeric (or 0/1) response, or the proportion of each category of a factor
# response (zero for categories that never occur).
observed_means <- function(data, response, conditions) {
  cells <- data |>
    mutate(round = if_else(round_c == -0.5, "pre", "post"),
           term = cell_labels(data[conditions]))
  if (!is.factor(data[[response]])) {
    return(summarise(cells, value = mean(.data[[response]]), .by = c(term, round)))
  }
  cells |>
    count(term, round, .category = .data[[response]], .drop = FALSE) |>
    mutate(.category = as.character(.category), value = n / sum(n), .by = c(term, round)) |>
    select(term, round, .category, value)
}

# Predicted and observed values for plotting: see plot_predictions().
prediction_data <- function(fit) {
  response <- all.vars(fit$formula$formula[[2]])
  x_levels <- condition_cells(fit)$term
  as_plot_data <- \(df) mutate(df, round = factor(round, levels = c("pre", "post")),
                               term = factor(term, levels = x_levels))
  predicted <- as_plot_data(cell_draws(fit, "epred"))
  observed <- as_plot_data(observed_means(fit$data, response, condition_variables(fit)))
  if (".category" %in% names(predicted)) {
    predicted <- mutate(predicted, .category = factor(.category, levels = fit$formula$family$cats))
    observed <- mutate(observed, .category = factor(.category, levels = fit$formula$family$cats))
  }
  list(predicted = predicted, observed = observed)
}

y_axis_label <- function(fit) {
  switch(family(fit)$family,
         lognormal = "Mean RT (ms)",
         bernoulli = "Probability",
         categorical = "Probability",
         stop("No y-axis label for family ", family(fit)$family))
}

# Points and bars for the predictions, crosses for the observed means.
prediction_layers <- function(predicted, observed) {
  x_var <- if (".category" %in% names(predicted)) ".category" else "term"
  dodge <- position_dodge(width = 0.5)
  list(
    ggdist::stat_pointinterval(aes(x = .data[[x_var]], y = value, color = round), data = predicted,
                               point_interval = ggdist::mean_qi, .width = 0.95, position = dodge),
    geom_point(aes(x = .data[[x_var]], y = value, color = round), data = observed,
               shape = 4, size = 3, position = dodge),
    labs(x = NULL, color = "Election",
         caption = "Points and bars: posterior mean and 95% CrI. Crosses: observed means.")
  )
}

# Model predictions for each condition before and after the election
# (population level, items left out): posterior mean and 95% CrI, with the
# observed cell means as crosses. Categorical models plot each category.
plot_predictions <- function(fit, title = NULL) {
  plot_data <- prediction_data(fit)
  ggplot() +
    prediction_layers(plot_data$predicted, plot_data$observed) +
    labs(y = y_axis_label(fit), title = title)
}

# The same, for several fits side by side (e.g. Maze and SPR), one panel per
# fit, each with its own y axis. `fits` is a named list; names label the panels.
plot_comparison <- function(fits, title = NULL) {
  if (is.null(names(fits)) || any(names(fits) == "")) stop("fits must be a named list")
  y_labels <- unique(map_chr(fits, y_axis_label))
  if (length(y_labels) > 1) stop("Fits to compare must be on the same scale, got: ", str_flatten_comma(y_labels))
  plot_data <- map(fits, prediction_data)
  stack <- \(part) map(plot_data, part) |> list_rbind(names_to = "model") |>
    mutate(model = factor(model, levels = names(fits)))
  ggplot() +
    prediction_layers(stack("predicted"), stack("observed")) +
    facet_wrap(~model, scales = "free_y") +
    labs(y = y_labels, title = title)
}

# Saved summaries ----------------------------------------------------------------

# A model's kind, the first part of its name: "maze", "spr", "cloze", ...
model_kind <- function(model) str_extract(model, "^[a-z]+")

# The scale each kind of model's saved estimates are reported on. Every kind's
# log-scale estimates are exponentiated: exp() of the posterior mean of the
# log-scale draws. RT models also have estimates in ms (round_estimates_ms).
summary_scales <- c(
  maze = str_c("exp(): ratio for effects and changes, median RT (ms) of an average-speed reader for cells; ",
               "round_estimates_ms: mean RT and differences in ms, over the sample's readers"),
  spr = str_c("exp(): ratio for effects and changes, median RT (ms) of an average-speed reader for cells; ",
              "round_estimates_ms: mean RT and differences in ms, over the sample's readers"),
  cloze = "exp(): odds ratio for effects and changes, odds for cells"
)
rt_model_kinds <- c("maze", "spr")

# Models fitted to pre-election data only, with the participant's own
# expectation as a predictor instead of round (spec names "..._by_expectation"
# or "..._by_uncertainty" in model_specs.R). They have no round term, so they
# get no round estimates; instead, predictions at a few values of the
# participant's own expectation (expectation_estimates()).
is_pre_election_model <- function(model) str_detect(model, "_by_(expectation|uncertainty)(_|$)")

# A model's formula, coefficients and round estimates, from the files
# model_results.Rmd saves in summary/<model>/, so a model's results can be
# used without loading the fit. `model` is the folder name, e.g.
# "maze_pronoun_1_2020_main". The tables have Term, Estimate, lower and upper
# columns first, so the manuscript's stats() and stats_text() can pick a row
# by number from any of them. The round estimates' Term is "<category>, <term>,
# <round>", leaving out a category the model doesn't have and the term
# "overall". RT models also have round_estimates_ms, with the same rows in ms.
# Estimates are on `scale` (see summary_scales).
read_model_summary <- function(model, summary_dir = here::here("analysis", "models", "summary")) {
  model_dir <- file.path(summary_dir, model)
  if (!dir.exists(model_dir)) {
    stop("No summary folder for '", model, "' in ", summary_dir, ". Models: ",
         str_flatten_comma(list.files(summary_dir)))
  }
  kind <- model_kind(model)
  if (!kind %in% names(summary_scales)) {
    stop("Don't know the scale of '", model, "': its name must start with one of ",
         str_flatten_comma(names(summary_scales)))
  }
  round_tables <- if (is_pre_election_model(model)) character(0) else
    c("round_estimates", if (kind %in% rt_model_kinds) "round_estimates_ms")
  # On the response scale (probability or ms), so not exponentiated below.
  expectation_tables <- if (is_pre_election_model(model)) "expectation_estimates" else character(0)
  tables <- c("formula", "coefs", round_tables, expectation_tables)
  paths <- set_names(file.path(model_dir, str_c(tables, ".rds")), tables)
  missing <- paths[!file.exists(paths)]
  if (length(missing) > 0) stop("Missing summary files: ", str_flatten_comma(missing))
  summaries <- map(paths, readRDS)

  exponentiate <- \(table) mutate(table, across(c(Estimate, lower, upper), exp))
  summaries$coefs <- exponentiate(summaries$coefs)
  if ("round_estimates" %in% round_tables) summaries$round_estimates <- exponentiate(summaries$round_estimates)
  summaries[round_tables] <- map(summaries[round_tables], label_round_terms)
  c(summaries, scale = summary_scales[[kind]])
}

# A model's saved cell estimates (cell_estimates.rds, from cell_estimates()),
# for the figures.
read_cell_estimates <- function(model, summary_dir = here::here("analysis", "models", "summary")) {
  path <- file.path(summary_dir, model, "cell_estimates.rds")
  if (!file.exists(path)) stop("No saved cell_estimates.rds for '", model, "' (re-knit model_results.Rmd): ", path)
  readRDS(path)
}

# What the supplement reports about a model: its formula, the priors set in
# model_specs.R (prior.rds), the observations and items it was fitted to
# (data_size.rds), and its fixed-effect coefficients on the model's own scale
# (log RT, log-odds), the scale the priors are on, so not exponentiated as in
# read_model_summary().
read_model_specification <- function(model, summary_dir = here::here("analysis", "models", "summary")) {
  model_dir <- file.path(summary_dir, model)
  if (!dir.exists(model_dir)) {
    stop("No summary folder for '", model, "' in ", summary_dir, ". Models: ",
         str_flatten_comma(list.files(summary_dir)))
  }
  tables <- c("formula", "prior", "data_size", "coefs")
  paths <- set_names(file.path(model_dir, str_c(tables, ".rds")), tables)
  missing <- paths[!file.exists(paths)]
  if (length(missing) > 0) stop("Missing summary files (re-knit model_results.Rmd): ", str_flatten_comma(missing))
  map(paths, readRDS)
}

# Adds the Term column to a table of round estimates (see read_model_summary()).
label_round_terms <- function(round_estimates) {
  category_label <- if (".category" %in% names(round_estimates)) str_c(round_estimates$.category, ", ") else ""
  round_estimates |>
    mutate(Term = str_c(category_label, if_else(term == "overall", "", str_c(term, ", ")), round)) |>
    relocate(Term, Estimate, lower, upper)
}

# Prints read_model_summary()'s tables with row numbers, to look up the row
# to pass to stats() / stats_text() in the manuscript. Returns them invisibly.
print_model_summary <- function(model, summary_dir = here::here("analysis", "models", "summary")) {
  summaries <- read_model_summary(model, summary_dir)
  for_printing <- \(table) table |>
    select(Term, Estimate, lower, upper) |>
    mutate(across(where(is.numeric), \(x) round(x, 2))) |>
    as.data.frame()
  cat("Model:", model, "\nScale:", summaries$scale, "\n\nFormula:\n")
  print(summaries$formula)
  cat("\nCoefficients (posterior mean, 95% CrI):\n")
  print(for_printing(summaries$coefs))
  if (is_pre_election_model(model)) {
    cat("\nPre-election data only: no estimates before and after the election.\n")
    return(invisible(summaries))
  }
  cat("\nEstimates before and after the election:\n")
  print(for_printing(summaries$round_estimates))
  if (!is.null(summaries$round_estimates_ms)) {
    cat("\nEstimates before and after the election, in ms:\n")
    print(for_printing(summaries$round_estimates_ms))
  }
  invisible(summaries)
}
