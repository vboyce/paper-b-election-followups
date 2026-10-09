# Summaries of fitted models: coefficients, estimates before and after the
# election, and plots of model predictions. Used by model_results.Rmd.

library(dplyr)
library(tidyr)
library(stringr)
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

# From a fitted model ----------------------------------------------------------

# The model's condition variable (pronoun_1, pronoun_pair), or NULL for a model
# whose only predictor is round_c. Stops if there is more than one.
condition_variable <- function(fit) {
  response <- all.vars(fit$formula$formula[[2]])
  groups <- unique(fit$ranef$group)
  conditions <- setdiff(names(fit$data), c(response, groups, "round_c"))
  if (length(conditions) > 1) stop("Expected at most one condition variable besides round_c, got: ",
                                   str_flatten_comma(conditions))
  if (length(conditions) == 0) NULL else conditions
}

# Population-level draws (item random effects left out) for every condition x
# round in the data. type = "linpred": the linear predictor (ms for the
# ex-Gaussian mean, log-odds for logistic models, log-odds vs. the reference
# category for categorical models); "epred": the expected value of the
# response (ms, probability, category probabilities).
cell_draws <- function(fit, type = c("linpred", "epred")) {
  type <- match.arg(type)
  condition <- condition_variable(fit)
  # Sorted so conditions come out in factor-level order
  grid <- distinct(fit$data[c(condition, "round_c")]) |> arrange(across(everything()))
  if (!setequal(grid$round_c, c(-0.5, 0.5))) stop("Expected round_c to be -0.5 (pre) and 0.5 (post)")

  add_draws <- if (type == "linpred") tidybayes::add_linpred_draws else tidybayes::add_epred_draws
  draws <- add_draws(grid, fit, re_formula = NA, value = "value") |>
    ungroup() |>
    mutate(round = if_else(round_c == -0.5, "pre", "post"),
           term = if (is.null(condition)) "overall" else as.character(.data[[condition]]))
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
# (post - pre), on the linear-predictor scale: for each condition, and for
# each condition vs. the reference condition (the first factor level).
round_estimates <- function(fit) {
  cells <- cell_draws(fit, "linpred")
  condition <- condition_variable(fit)
  draws <- if (is.null(condition)) cells else {
    bind_rows(cells, contrast_draws(cells, reference = levels(fit$data[[condition]])[1]))
  }
  draws |>
    with_round_change() |>
    summarise_estimates()
}

# Plots --------------------------------------------------------------------------

# Observed cell means, on the same scale as the "epred" draws: the mean of a
# numeric (or 0/1) response, or the proportion of each category of a factor
# response (zero for categories that never occur).
observed_means <- function(data, response, condition) {
  cells <- data |>
    mutate(round = if_else(round_c == -0.5, "pre", "post"),
           term = if (is.null(condition)) "overall" else as.character(.data[[condition]]))
  if (!is.factor(data[[response]])) {
    return(summarise(cells, value = mean(.data[[response]]), .by = c(term, round)))
  }
  cells |>
    count(term, round, .category = .data[[response]], .drop = FALSE) |>
    mutate(.category = as.character(.category), value = n / sum(n), .by = c(term, round)) |>
    select(term, round, .category, value)
}

# Model predictions for each condition before and after the election
# (population level, items left out): posterior mean and 95% CrI, with the
# observed cell means as crosses. Categorical models plot each category.
plot_predictions <- function(fit, title = NULL) {
  condition <- condition_variable(fit)
  response <- all.vars(fit$formula$formula[[2]])
  y_label <- switch(family(fit)$family,
                    exgaussian = "Mean RT (ms)",
                    bernoulli = "Probability",
                    categorical = "Probability",
                    stop("No y-axis label for family ", family(fit)$family))
  x_levels <- if (is.null(condition)) "overall" else levels(fit$data[[condition]])

  as_plot_data <- \(df) mutate(df, round = factor(round, levels = c("pre", "post")),
                               term = factor(term, levels = x_levels))
  predicted <- as_plot_data(cell_draws(fit, "epred"))
  observed <- as_plot_data(observed_means(fit$data, response, condition))
  x_var <- if (".category" %in% names(predicted)) ".category" else "term"
  if (x_var == ".category") {
    predicted <- mutate(predicted, .category = factor(.category, levels = fit$formula$family$cats))
    observed <- mutate(observed, .category = factor(.category, levels = fit$formula$family$cats))
  }

  dodge <- position_dodge(width = 0.5)
  ggplot(predicted, aes(x = .data[[x_var]], y = value, color = round)) +
    ggdist::stat_pointinterval(point_interval = ggdist::mean_qi, .width = 0.95, position = dodge) +
    geom_point(data = observed, shape = 4, size = 3, position = dodge) +
    labs(x = NULL, y = y_label, color = "Election", title = title,
         caption = "Points and bars: posterior mean and 95% CrI. Crosses: observed means.")
}
