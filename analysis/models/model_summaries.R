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

# For models with centered (numeric) conditions: each effect before and after
# the election, from coefficient draws (one column per coefficient, named as
# in brms without "b_"). An effect's value at pre/post is its coefficient
# -/+ 0.5 times its interaction with round_c (the Intercept's is round_c).
effect_draws <- function(coefs, covariates = character(0)) {
  effects <- setdiff(names(coefs), c(".draw", covariates)) |> discard(\(name) str_detect(name, "round_c"))
  map(effects, \(effect) {
    round_term <- if (effect == "Intercept") "round_c" else str_c(effect, ":round_c")
    if (!round_term %in% names(coefs)) stop("No coefficient ", round_term, " for the effect ", effect)
    tibble(.draw = coefs$.draw, term = effect,
           pre = coefs[[effect]] - 0.5 * coefs[[round_term]],
           post = coefs[[effect]] + 0.5 * coefs[[round_term]])
  }) |>
    list_rbind() |>
    pivot_longer(c(pre, post), names_to = "round", values_to = "value")
}

round_levels <- c("pre", "post", "post - pre")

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
# coding (see pronoun_2_rows() in model_specs.R); "overall" with no condition.
cell_labels <- function(conditions) {
  if (ncol(conditions) == 0) return(rep("overall", nrow(conditions)))
  if (ncol(conditions) == 1 && is.factor(conditions[[1]])) return(as.character(conditions[[1]]))
  if (setequal(names(conditions), c("pronoun_2_c", "mismatch_c"))) {
    pronoun_2 <- if_else(conditions$pronoun_2_c == 0.5, "she", "he")
    other <- if_else(pronoun_2 == "she", "he", "she")
    pronoun_1 <- if_else(conditions$mismatch_c == 0.5, other, pronoun_2)
    return(str_c(pronoun_1, "–", pronoun_2))
  }
  stop("Don't know how to label cells of: ", str_flatten_comma(names(conditions)))
}

# From a fitted model ----------------------------------------------------------

# Centered covariates (speed_c: reading speed in the SPR models). Not
# conditions: predictions hold them at 0 (an average reader) and the
# before/after estimates leave them out.
covariates <- c("speed_c")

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
# round in the data. type = "linpred": the linear predictor (ms for the
# ex-Gaussian mean, log-odds for logistic models, log-odds vs. the reference
# category for categorical models); "epred": the expected value of the
# response (ms, probability, category probabilities).
cell_draws <- function(fit, type = c("linpred", "epred")) {
  type <- match.arg(type)
  if (!setequal(fit$data$round_c, c(-0.5, 0.5))) stop("Expected round_c to be -0.5 (pre) and 0.5 (post)")
  grid <- cross_join(condition_cells(fit), tibble(round_c = c(-0.5, 0.5)))
  for (covariate in intersect(covariates, names(fit$data))) grid[[covariate]] <- 0

  add_draws <- if (type == "linpred") tidybayes::add_linpred_draws else tidybayes::add_epred_draws
  draws <- add_draws(grid, fit, re_formula = NA, value = "value") |>
    ungroup() |>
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
# (post - pre), on the linear-predictor scale. With a factor condition: each
# condition, and each condition vs. the reference (the first factor level).
# With centered numeric conditions: each effect (coefficient) of mu.
round_estimates <- function(fit) {
  conditions <- condition_variables(fit)
  draws <- if (length(conditions) == 0) {
    cell_draws(fit, "linpred")
  } else if (length(conditions) == 1 && is.factor(fit$data[[conditions]])) {
    cells <- cell_draws(fit, "linpred")
    bind_rows(cells, contrast_draws(cells, reference = levels(fit$data[[conditions]])[1]))
  } else if (all(map_lgl(fit$data[conditions], is.numeric))) {
    effect_draws(mu_coef_draws(fit), covariates = covariates)
  } else {
    stop("Don't know how to summarise conditions: ", str_flatten_comma(conditions))
  }
  draws |>
    with_round_change() |>
    summarise_estimates()
}

# Draws of the coefficients for mu (the mean), one column per coefficient,
# named as in brms without "b_" (leaving out other distributional parameters'
# coefficients, e.g. b_beta_*).
mu_coef_draws <- function(fit) {
  other_dpars <- setdiff(names(brmsterms(fit$formula)$dpars), "mu")
  draws <- posterior::as_draws_df(fit, variable = "^b_", regex = TRUE) |>
    as_tibble() |>
    select(.draw, starts_with("b_"))
  if (length(other_dpars) > 0) {
    draws <- select(draws, -matches(str_c("^b_(", str_flatten(other_dpars, "|"), ")_")))
  }
  rename_with(draws, \(name) str_remove(name, "^b_"), starts_with("b_"))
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
         exgaussian = "Mean RT (ms)",
         shifted_lognormal = "Mean RT (ms)",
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

# The scale each kind of model's saved estimates are reported on, by the model
# name's first part. Maze is in ms. SPR (log(RT - shift)) and cloze (log-odds)
# are exponentiated: ratios for SPR, odds and odds ratios for cloze.
summary_scales <- c(
  maze = "ms (ex-Gaussian mean; beta_ terms are log scale)",
  spr = "exp(): ratio of RT - shift for effects and changes, ms above the shift for cells",
  cloze = "exp(): odds ratio for effects and changes, odds for cells"
)
exponentiated_summaries <- c("spr", "cloze")

# A model's formula, coefficients and round estimates, from the files
# model_results.Rmd saves in summary/<model>/, so a model's results can be
# used without loading the fit. `model` is the folder name, e.g.
# "maze_pronoun_1_2020_main". Both tables have Term, Estimate, lower and upper
# columns first, so the manuscript's stats() and stats_text() can pick a row
# by number from either. The round estimates' Term is "<category>, <term>,
# <round>", leaving out a category the model doesn't have and the term
# "overall". Estimates are on `scale` (see summary_scales); exponentiated
# estimates are exp() of the posterior mean of the log-scale draws.
read_model_summary <- function(model, summary_dir = here::here("analysis", "models", "summary")) {
  model_dir <- file.path(summary_dir, model)
  if (!dir.exists(model_dir)) {
    stop("No summary folder for '", model, "' in ", summary_dir, ". Models: ",
         str_flatten_comma(list.files(summary_dir)))
  }
  kind <- str_extract(model, "^[a-z]+")
  if (!kind %in% names(summary_scales)) {
    stop("Don't know the scale of '", model, "': its name must start with one of ",
         str_flatten_comma(names(summary_scales)))
  }
  paths <- file.path(model_dir, c("formula.rds", "coefs.rds", "round_estimates.rds"))
  names(paths) <- c("formula", "coefs", "round_estimates")
  missing <- paths[!file.exists(paths)]
  if (length(missing) > 0) stop("Missing summary files: ", str_flatten_comma(missing))
  summaries <- map(paths, readRDS)

  category_label <- if (".category" %in% names(summaries$round_estimates)) {
    str_c(summaries$round_estimates$.category, ", ")
  } else {
    ""
  }
  summaries$round_estimates <- summaries$round_estimates |>
    mutate(Term = str_c(category_label, if_else(term == "overall", "", str_c(term, ", ")), round)) |>
    relocate(Term, Estimate, lower, upper)
  if (kind %in% exponentiated_summaries) {
    exponentiate <- \(table) mutate(table, across(c(Estimate, lower, upper), exp))
    summaries$coefs <- exponentiate(summaries$coefs)
    summaries$round_estimates <- exponentiate(summaries$round_estimates)
  }
  c(summaries, scale = summary_scales[[kind]])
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
  cat("\nEstimates before and after the election:\n")
  print(for_printing(summaries$round_estimates))
  invisible(summaries)
}
