# Tests for analysis/models/model_summaries.R
#
#   Rscript -e 'testthat::test_dir("analysis/models/tests")'
#
# The integration tests read fitted models from analysis/models/fits/ (not in
# git; fit them with fit_model.R first). The unit tests use small made-up draws.

library(testthat)
library(dplyr)
library(here)
library(brms)
library(stringr)
source(here("analysis", "models", "model_summaries.R"))

load_fit <- function(label) {
  path <- here("analysis", "models", "fits", paste0(label, "_main.rds"))
  if (!file.exists(path)) stop("These tests need the fitted model ", path, "; fit it with fit_model.R")
  readRDS(path)
}

# Integration ------------------------------------------------------------------

test_that("round_estimates splits a pronoun effect into pre, post and post - pre", {
  fit <- load_fit("maze_pronoun_1_2020")
  b <- fixef(fit)[, "Estimate"]

  she <- round_estimates(fit) |> filter(term == "she vs. he")

  expect_equal(as.character(she$round), c("pre", "post", "post - pre", "pre and post"))
  expect_equal(she$Estimate[she$round == "post - pre"], b[["pronoun_1she:round_c"]], tolerance = 1e-8)
  expect_equal(she$Estimate[she$round == "pre"],
               b[["pronoun_1she"]] - 0.5 * b[["pronoun_1she:round_c"]], tolerance = 1e-8)
})

test_that("round_estimates lists conditions in factor-level order, then the contrasts", {
  fit <- load_fit("maze_pronoun_1_2024")

  terms <- unique(round_estimates(fit)$term)

  expect_equal(terms, c("he", "she", "they", "she vs. he", "they vs. he"))
})

test_that("round_estimates gives centered effects before and after the election, and their change", {
  fit <- load_fit("maze_pronoun_2_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  mismatch <- filter(estimates, term == "mismatch_c")

  expect_setequal(unique(estimates$term)[1:4], c("Intercept", "pronoun_2_c", "mismatch_c", "pronoun_2_c:mismatch_c"))
  expect_equal(mismatch$Estimate[mismatch$round == "post - pre"], b[["mismatch_c:round_c"]], tolerance = 1e-8)
  expect_equal(mismatch$Estimate[mismatch$round == "pre"],
               b[["mismatch_c"]] - 0.5 * b[["mismatch_c:round_c"]], tolerance = 1e-8)
})

test_that("round_estimates on the log scale is the coefficients: averaging over centered speed is speed 0", {
  fit <- load_fit("spr_pronoun_1_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  she <- filter(estimates, term == "she vs. he")
  he <- filter(estimates, term == "he")

  expect_equal(unique(estimates$term), c("he", "she", "they", "she vs. he", "they vs. he"))
  expect_equal(she$Estimate[she$round == "post - pre"], b[["pronoun_1she:round_c"]], tolerance = 1e-8)
  expect_equal(he$Estimate[he$round == "pre"], b[["Intercept"]] - 0.5 * b[["round_c"]], tolerance = 1e-8)
})

# Expected RT (ms) of a cell, averaged over the readers' speeds in the data, per draw.
mean_epred_over_readers <- function(fit, cell) {
  newdata <- mutate(fit$data, !!!cell)
  rowMeans(posterior_epred(fit, newdata = newdata, re_formula = NA))
}

test_that("round_estimates in ms averages expected RTs over readers' speeds, then takes differences", {
  fit <- load_fit("maze_pronoun_1_2020")
  he_pre <- mean_epred_over_readers(fit, list(pronoun_1 = factor("he", levels(fit$data$pronoun_1)), round_c = -0.5))
  she_pre <- mean_epred_over_readers(fit, list(pronoun_1 = factor("she", levels(fit$data$pronoun_1)), round_c = -0.5))

  estimates <- round_estimates(fit, "epred")

  expect_equal(filter(estimates, term == "he", round == "pre")$Estimate, mean(he_pre), tolerance = 1e-8)
  expect_equal(filter(estimates, term == "she vs. he", round == "pre")$Estimate, mean(she_pre - he_pre),
               tolerance = 1e-8)
})

test_that("round_estimates in ms gives centered effects as differences between cells' expected RTs", {
  fit <- load_fit("maze_pronoun_2_2020")
  cell <- \(pronoun_2_c, mismatch_c) mean_epred_over_readers(fit, list(pronoun_2_c = pronoun_2_c,
                                                                       mismatch_c = mismatch_c, round_c = 0.5))
  he_he <- cell(-0.5, -0.5)
  she_he <- cell(-0.5, 0.5)
  she_she <- cell(0.5, -0.5)
  he_she <- cell(0.5, 0.5)

  estimates <- round_estimates(fit, "epred") |> filter(round == "post")

  # The centered effects come first; the rows appended after them are tested below.
  expect_equal(head(estimates$term, 4), c("Intercept", "pronoun_2_c", "mismatch_c", "pronoun_2_c:mismatch_c"))
  expect_equal(estimates$Estimate[estimates$term == "mismatch_c"],
               mean((she_he + he_she) / 2 - (he_he + she_she) / 2), tolerance = 1e-8)
})

test_that("round_estimates appends each term pooled over pre and post, which on the log scale is its coefficient", {
  fit <- load_fit("maze_pronoun_2_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  pooled <- filter(estimates, round == "pre and post")

  # The centered effects' rows (the rows appended after them are tested below).
  n_terms <- 4
  expect_equal(head(as.character(estimates$round), 4 * n_terms),
               c(rep(c("pre", "post", "post - pre"), each = 1, times = n_terms), rep("pre and post", n_terms)))
  expect_equal(head(pooled$term, n_terms), c("Intercept", "pronoun_2_c", "mismatch_c", "pronoun_2_c:mismatch_c"))
  expect_equal(pooled$Estimate[pooled$term == "mismatch_c"], b[["mismatch_c"]], tolerance = 1e-8)
})

test_that("round_estimates in ms pools a contrast as the mean of its pre and post values", {
  fit <- load_fit("maze_pronoun_1_2020")
  she <- round_estimates(fit, "epred") |> filter(term == "she vs. he")

  expect_equal(as.character(she$round), c("pre", "post", "post - pre", "pre and post"))
  expect_equal(she$Estimate[she$round == "pre and post"], mean(she$Estimate[she$round %in% c("pre", "post")]),
               tolerance = 1e-8)
})

test_that("round_estimates names categorical outcomes and matches their coefficients", {
  fit <- load_fit("cloze_multinomial_2024")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  they <- filter(estimates, .category == "they vs. he")

  expect_setequal(unique(estimates$.category), c("she vs. he", "they vs. he", "hedged vs. he", "they vs. she"))
  expect_equal(they$term, rep("overall", 4))
  expect_equal(they$Estimate[they$round == "post - pre"], b[["muthey_round_c"]], tolerance = 1e-8)
  expect_equal(they$Estimate[they$round == "pre"],
               b[["muthey_Intercept"]] - 0.5 * b[["muthey_round_c"]], tolerance = 1e-8)
  she <- filter(estimates, .category == "she vs. he")
  expect_equal(she$Estimate[she$round == "post - pre"], b[["mushe_round_c"]], tolerance = 1e-8)
})

test_that("round_estimates adds they vs. she for categorical models, after every other row", {
  fit <- load_fit("cloze_multinomial_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  they_vs_she <- filter(estimates, .category == "they vs. she")

  expect_equal(as.character(they_vs_she$round), c("pre", "post", "post - pre", "pre and post"))
  expect_equal(they_vs_she$Estimate[they_vs_she$round == "post - pre"],
               b[["muthey_round_c"]] - b[["mushe_round_c"]], tolerance = 1e-8)
  expect_equal(they_vs_she$Estimate[they_vs_she$round == "pre and post"],
               b[["muthey_Intercept"]] - b[["mushe_Intercept"]], tolerance = 1e-8)
  # Appended at the end, so the manuscript's row numbers for the other rows don't change.
  expect_equal(tail(estimates$.category, 4), rep("they vs. she", 4))
})

test_that("round_estimates for the party-adjusted cloze model averages over the sessions' parties", {
  fit <- load_fit("cloze_multinomial_party_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  she <- filter(estimates, .category == "she vs. he")

  # Party is a covariate, not a condition: one "overall" term per category.
  expect_equal(she$term, rep("overall", 4))
  expect_equal(she$Estimate[she$round == "post - pre"], b[["mushe_round_c"]], tolerance = 1e-8)
  # Pre: the linear predictor averaged over the fitted sessions, each at its own party.
  party_shares <- colMeans(model.matrix(~ party, fit$data))[-1]
  party_effects <- b[str_detect(names(b), "^mushe_party")]
  expect_equal(length(party_effects), length(party_shares))
  expect_equal(she$Estimate[she$round == "pre"],
               b[["mushe_Intercept"]] - 0.5 * b[["mushe_round_c"]] + sum(party_shares * party_effects),
               tolerance = 1e-8)
})

test_that("coef_summary matches brms's fixed-effect estimates and 95% intervals", {
  fit <- load_fit("maze_pronoun_1_2020")
  brms_coefs <- fixef(fit)

  coefs <- coef_summary(fit)

  expect_equal(coefs$Term, rownames(brms_coefs))
  expect_equal(coefs$Estimate, unname(brms_coefs[, "Estimate"]), tolerance = 1e-8)
  expect_equal(coefs$lower, unname(brms_coefs[, "Q2.5"]), tolerance = 1e-8)
  expect_equal(coefs$upper, unname(brms_coefs[, "Q97.5"]), tolerance = 1e-8)
})

# Units ----------------------------------------------------------------------

# Two draws of three conditions in two rounds; values chosen so differences are easy to read.
cells <- tibble(
  .draw = rep(1:2, each = 6),
  round = rep(rep(c("pre", "post"), each = 3), 2),
  term = rep(c("he", "she", "they"), 4),
  value = c(10, 13, 15, 20, 21, 30,
            11, 15, 15, 22, 22, 31)
)

test_that("contrast_draws subtracts the reference condition within each draw and round", {
  contrasts <- contrast_draws(cells, reference = "he")

  she <- filter(contrasts, term == "she vs. he") |> arrange(.draw, round)
  expect_equal(she$round, c("post", "pre", "post", "pre"))
  expect_equal(she$value, c(1, 3, 0, 4))
  expect_setequal(unique(contrasts$term), c("she vs. he", "they vs. he"))
})

test_that("contrast_draws stops if the reference condition is missing", {
  expect_error(contrast_draws(cells, reference = "it"), "reference")
})

test_that("contrast_draws stops if the reference condition is missing from one round", {
  no_post_he <- filter(cells, !(round == "post" & term == "he"))
  expect_error(contrast_draws(no_post_he, reference = "he"))
})

test_that("with_round_change adds post - pre for each term within each draw", {
  with_change <- with_round_change(cells)

  she_change <- filter(with_change, term == "she", round == "post - pre") |> arrange(.draw)
  expect_equal(she_change$value, c(21 - 13, 22 - 15))
  expect_equal(nrow(with_change), nrow(cells) + nrow(cells) / 2)
})

test_that("pooled_over_rounds averages pre and post within each draw", {
  pooled <- pooled_over_rounds(cells) |> filter(term == "she") |> arrange(.draw)

  expect_equal(pooled$round, c("pre and post", "pre and post"))
  expect_equal(pooled$value, c((13 + 21) / 2, (15 + 22) / 2))
})

test_that("with_round_change stops unless every term has both pre and post", {
  expect_error(with_round_change(filter(cells, !(round == "post" & term == "she"))), "pre and post")
})

test_that("summarise_estimates gives the mean and 95% interval, rounds in pre, post, change order", {
  draws <- tibble(.draw = 1:1001, term = "she", round = "post", value = 0:1000) |>
    bind_rows(tibble(.draw = 1:1001, term = "she", round = "pre", value = 0)) |>
    bind_rows(tibble(.draw = 1:1001, term = "she", round = "post - pre", value = 1))

  estimates <- summarise_estimates(draws)

  expect_equal(as.character(estimates$round), c("pre", "post", "post - pre"))
  post <- filter(estimates, round == "post")
  expect_equal(c(post$Estimate, post$lower, post$upper), c(500, 25, 975))
})

test_that("observed_means averages a numeric response by condition and round", {
  data <- tibble(rt = c(100, 200, 300, 500), pronoun_1 = factor(c("he", "he", "she", "she")),
                 round_c = c(-0.5, -0.5, -0.5, 0.5))

  observed <- observed_means(data, response = "rt", conditions = "pronoun_1") |> arrange(term, round)

  expect_equal(observed$term, c("he", "she", "she"))
  expect_equal(observed$round, c("pre", "post", "pre"))
  expect_equal(observed$value, c(150, 500, 300))
})

test_that("observed_means gives proportions of each category for a factor response", {
  data <- tibble(choice = factor(c("he", "she", "she", "they"), levels = c("he", "she", "they", "hedged")),
                 round_c = -0.5)

  observed <- observed_means(data, response = "choice", conditions = character(0))

  expect_equal(observed$.category, c("he", "she", "they", "hedged"))
  expect_equal(observed$value, c(0.25, 0.5, 0.25, 0))
  expect_equal(unique(observed$term), "overall")
})

test_that("plot_predictions draws one interval per condition x round (x category)", {
  maze <- ggplot2::ggplot_build(plot_predictions(load_fit("maze_pronoun_1_2020")))
  cloze <- ggplot2::ggplot_build(plot_predictions(load_fit("cloze_multinomial_2024")))

  expect_equal(nrow(maze$data[[1]]), 3 * 2)
  expect_equal(nrow(cloze$data[[1]]), 4 * 2)
})

# One draw of a 2 x 2 of centered conditions in one round: x_c, y_c = -/+0.5.
centered_cells <- tibble(term = c("a", "b", "c", "d"), x_c = c(-0.5, -0.5, 0.5, 0.5), y_c = c(-0.5, 0.5, -0.5, 0.5))
centered_cell_draws <- tibble(.draw = 1, round = "post", term = c("a", "b", "c", "d"), value = c(10, 20, 40, 70))

test_that("centered_effect_draws gives the grand mean, mean differences and difference of differences", {
  effects <- centered_effect_draws(centered_cell_draws, centered_cells)

  expect_equal(effects$term, c("Intercept", "x_c", "y_c", "x_c:y_c"))
  expect_equal(effects$value, c(35, (40 + 70) / 2 - (10 + 20) / 2, (20 + 70) / 2 - (10 + 40) / 2,
                                (70 - 20) - (40 - 10)))
})

test_that("centered_effect_draws stops unless the cells are every combination of -/+0.5", {
  expect_error(centered_effect_draws(centered_cell_draws, mutate(centered_cells, x_c = x_c * 2)), "0.5")
  expect_error(centered_effect_draws(filter(centered_cell_draws, term != "d"), centered_cells))
})

test_that("cell_labels names centered pronoun-2 cells by their pronoun pair", {
  grid <- tibble(pronoun_2_c = c(-0.5, -0.5, 0.5, 0.5), mismatch_c = c(-0.5, 0.5, -0.5, 0.5))

  expect_equal(cell_labels(grid), c("he–he", "she–he", "she–she", "he–she"))
})

test_that("cell_labels names pronoun-1 x pronoun-2 cells by their pronoun pair", {
  grid <- tibble(pronoun_1_c = c(-0.5, -0.5, 0.5, 0.5), pronoun_2_c = c(-0.5, 0.5, -0.5, 0.5))

  expect_equal(cell_labels(grid), c("he–he", "he–she", "she–he", "she–she"))
})

test_that("round_estimates for the pronoun-pair model gives pronoun 1, pronoun 2 and their interaction", {
  fit <- load_fit("maze_pronoun_pair_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  pronoun_1 <- filter(estimates, term == "pronoun_1_c")
  match <- filter(estimates, term == "pronoun_1_c:pronoun_2_c")

  expect_equal(unique(estimates$term), c("Intercept", "pronoun_1_c", "pronoun_2_c", "pronoun_1_c:pronoun_2_c", "mismatch - match",
                                         "mismatch - match, he second", "mismatch - match, she second",
                                         "she second - he second penalty"))
  expect_equal(pronoun_1$Estimate[pronoun_1$round == "post - pre"], b[["pronoun_1_c:round_c"]], tolerance = 1e-8)
  expect_equal(match$Estimate[match$round == "pre"],
               b[["pronoun_1_c:pronoun_2_c"]] - 0.5 * b[["pronoun_1_c:pronoun_2_c:round_c"]], tolerance = 1e-8)
})

test_that("round_estimates for the pronoun-pair model appends the mismatch penalty, mismatch - match cells", {
  fit <- load_fit("maze_pronoun_pair_2020")
  b <- fixef(fit)[, "Estimate"]
  match_is <- \(terms) terms %in% c("he–he", "she–she")

  estimates <- round_estimates(fit)
  penalty <- filter(estimates, term == "mismatch - match")
  interaction <- filter(estimates, term == "pronoun_1_c:pronoun_2_c")
  cells <- cell_draws(fit, "epred") |>
    summarise(value = mean(value[!match_is(term)]) - mean(value[match_is(term)]), .by = c(.draw, round)) |>
    summarise(Estimate = mean(value), .by = round)
  in_ms <- filter(round_estimates(fit, "epred"), term == "mismatch - match")

  # Rows 17-20, right after the model's own terms (the manuscript cites them by row).
  expect_equal(estimates$term[17:20], rep("mismatch - match", 4))
  expect_equal(as.character(penalty$round), c("pre", "post", "post - pre", "pre and post"))
  expect_equal(penalty$Estimate, -interaction$Estimate / 2, tolerance = 1e-8)
  expect_equal(penalty$Estimate[penalty$round == "pre and post"], -b[["pronoun_1_c:pronoun_2_c"]] / 2, tolerance = 1e-8)
  expect_equal(in_ms$Estimate[1:2], cells$Estimate[match(c("pre", "post"), cells$round)], tolerance = 1e-8)
})

test_that("round_estimates for the pronoun-2 model appends pronoun 2's effect within match and within mismatch pairs", {
  fit <- load_fit("maze_pronoun_2_2020")
  b <- fixef(fit)[, "Estimate"]
  on_log_scale <- round_estimates(fit)
  in_ms <- round_estimates(fit, "epred")
  cell_means <- cell_draws(fit, "epred") |>
    pivot_wider(names_from = term, values_from = value) |>
    mutate(within_match = `she–she` - `he–he`, within_mismatch = `he–she` - `she–he`) |>
    summarise(across(c(within_match, within_mismatch), mean), .by = round)
  estimate <- \(estimates, term_name, round_name) {
    estimates$Estimate[estimates$term == term_name & estimates$round == round_name]
  }

  expect_equal(tail(in_ms$term, 8), rep(c("she - he (pronoun 2), match", "she - he (pronoun 2), mismatch"), each = 4))
  # On the log scale, the nested coding's coefficients: pronoun 2's effect at
  # mismatch_c = -0.5 (match) and +0.5 (mismatch), pooled over rounds.
  expect_equal(estimate(on_log_scale, "she - he (pronoun 2), match", "pre and post"),
               b[["pronoun_2_c"]] - 0.5 * b[["pronoun_2_c:mismatch_c"]], tolerance = 1e-8)
  expect_equal(estimate(on_log_scale, "she - he (pronoun 2), mismatch", "post - pre"),
               b[["pronoun_2_c:round_c"]] + 0.5 * b[["pronoun_2_c:mismatch_c:round_c"]], tolerance = 1e-8)
  expect_equal(estimate(in_ms, "she - he (pronoun 2), match", "pre"),
               cell_means$within_match[cell_means$round == "pre"], tolerance = 1e-8)
  expect_equal(estimate(in_ms, "she - he (pronoun 2), mismatch", "post"),
               cell_means$within_mismatch[cell_means$round == "post"], tolerance = 1e-8)
})

test_that("round_estimates for the pronoun-pair model appends the mismatch penalty by second pronoun, and their difference", {
  fit <- load_fit("maze_pronoun_pair_2020")
  in_ms <- round_estimates(fit, "epred")
  cell_means <- cell_draws(fit, "epred") |>
    pivot_wider(names_from = term, values_from = value) |>
    mutate(he_second = `she–he` - `he–he`, she_second = `he–she` - `she–she`) |>
    summarise(across(c(he_second, she_second), mean), .by = round)
  estimate <- \(term_name, round_name) in_ms$Estimate[in_ms$term == term_name & in_ms$round == round_name]
  pronoun_1_pooled <- estimate("pronoun_1_c", "pre and post")

  expect_equal(tail(in_ms$term, 12), rep(c("mismatch - match, he second", "mismatch - match, she second",
                                           "she second - he second penalty"), each = 4))
  expect_equal(estimate("mismatch - match, he second", "pre"), cell_means$he_second[cell_means$round == "pre"], tolerance = 1e-8)
  expect_equal(estimate("mismatch - match, she second", "post"), cell_means$she_second[cell_means$round == "post"], tolerance = 1e-8)
  # The difference of the two penalties is -2 x the pronoun-1 effect.
  expect_equal(estimate("she second - he second penalty", "pre and post"), -2 * pronoun_1_pooled, tolerance = 1e-8)
})

test_that("cell_labels uses a single factor condition as is, and 'overall' with no condition", {
  expect_equal(cell_labels(tibble(pronoun_1 = factor(c("she", "he")))), c("she", "he"))
  expect_equal(cell_labels(tibble(.rows = 2)), c("overall", "overall"))
})

test_that("cell_labels stops for conditions it doesn't know how to name", {
  expect_error(cell_labels(tibble(x_c = 0.5, y_c = -0.5)), "x_c")
})

test_that("plot_comparison puts each fit in its own panel, one interval per condition x round", {
  fits <- list(Maze = load_fit("maze_pronoun_1_2020"), SPR = load_fit("spr_pronoun_1_2020"))

  built <- ggplot2::ggplot_build(plot_comparison(fits))

  expect_equal(nrow(built$data[[1]]), 2 * 3 * 2)
  expect_equal(as.character(built$layout$layout$model), c("Maze", "SPR"))
})

# Saved summaries --------------------------------------------------------------

# A summary folder like those model_results.Rmd writes, with made-up contents.
write_fake_summary <- function(summary_dir, model) {
  model_dir <- file.path(summary_dir, model)
  dir.create(model_dir, recursive = TRUE)
  saveRDS(brmsformula(rt ~ pronoun_1 * round_c), file.path(model_dir, "formula.rds"))
  saveRDS(tibble(Term = "Intercept", Estimate = 0.5, lower = 0.25, upper = 0.75),
          file.path(model_dir, "coefs.rds"))
  saveRDS(tibble(term = "she vs. he", round = factor("pre"), Estimate = 0.1, lower = -0.2, upper = 0.4),
          file.path(model_dir, "round_estimates.rds"))
  if (str_detect(model, "^(maze|spr)_")) {
    saveRDS(tibble(term = "she vs. he", round = factor("post"), Estimate = 42.5, lower = -10.25, upper = 90),
            file.path(model_dir, "round_estimates_ms.rds"))
  }
}

test_that("print_model_summary prints the formula, coefficients and round estimates", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")

  printed <- capture.output(print_model_summary("maze_pronoun_1_2020_main", summary_dir))

  expect_true(any(grepl("rt ~ pronoun_1 * round_c", printed, fixed = TRUE)))
  expect_true(any(grepl("^\\s*1\\s+Intercept\\s+1.65\\s+1.28\\s+2.12", printed)))
  expect_true(any(grepl("^\\s*1\\s+she vs. he, pre\\s+1.11\\s+0.82\\s+1.49", printed)))
  expect_true(any(grepl("^\\s*1\\s+she vs. he, post\\s+42.5\\s+-10.25\\s+90", printed)))
})

test_that("read_model_summary labels each round estimate's Term by term and round, for picking rows by number", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")

  summaries <- read_model_summary("maze_pronoun_1_2020_main", summary_dir)

  expect_named(summaries, c("formula", "coefs", "round_estimates", "round_estimates_ms", "scale"))
  expect_equal(names(summaries$round_estimates)[1:4], c("Term", "Estimate", "lower", "upper"))
  expect_equal(summaries$round_estimates$Term, "she vs. he, pre")
  expect_equal(summaries$round_estimates_ms$Term, "she vs. he, post")
  expect_equal(summaries$coefs$Term, "Intercept")
})

test_that("print_model_summary stops for an unknown model, listing the known ones", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")

  expect_error(print_model_summary("maze_pronoun_1_2020", summary_dir), "maze_pronoun_1_2020_main")
})

test_that("print_model_summary stops if a summary file is missing", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")
  file.remove(file.path(summary_dir, "maze_pronoun_1_2020_main", "coefs.rds"))

  expect_error(print_model_summary("maze_pronoun_1_2020_main", summary_dir), "coefs.rds")
})

test_that("read_model_summary exponentiates log-scale estimates and keeps the ms estimates in ms", {
  summary_dir <- withr::local_tempdir()
  for (model in c("maze_pronoun_1_2020_main", "spr_pronoun_1_2020_main", "cloze_she_vs_he_2020_main")) {
    write_fake_summary(summary_dir, model)
  }

  maze <- read_model_summary("maze_pronoun_1_2020_main", summary_dir)
  spr <- read_model_summary("spr_pronoun_1_2020_main", summary_dir)
  cloze <- read_model_summary("cloze_she_vs_he_2020_main", summary_dir)

  expect_equal(maze$coefs$Estimate, exp(0.5))
  expect_equal(spr$coefs$upper, exp(0.75))
  expect_equal(maze$round_estimates_ms[, c("Estimate", "lower", "upper")],
               tibble(Estimate = 42.5, lower = -10.25, upper = 90))
  expect_equal(cloze$round_estimates[, c("Estimate", "lower", "upper")],
               tibble(Estimate = exp(0.1), lower = exp(-0.2), upper = exp(0.4)))
  expect_false("round_estimates_ms" %in% names(cloze))
  expect_match(cloze$scale, "odds ratio")
  expect_match(maze$scale, "ms")
})

test_that("read_model_summary stops if an RT model has no ms estimates", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "spr_pronoun_1_2020_main")
  file.remove(file.path(summary_dir, "spr_pronoun_1_2020_main", "round_estimates_ms.rds"))

  expect_error(read_model_summary("spr_pronoun_1_2020_main", summary_dir), "round_estimates_ms.rds")
})

test_that("is_pre_election_model picks the pre-election-only (by-expectation / by-uncertainty) models by name", {
  expect_true(is_pre_election_model("cloze_she_by_expectation_2020_main"))
  expect_true(is_pre_election_model("cloze_they_by_uncertainty_2024_main"))
  expect_true(is_pre_election_model("maze_pronoun_1_by_expectation_2024"))
  expect_false(is_pre_election_model("maze_pronoun_1_2020_main"))
  expect_false(is_pre_election_model("cloze_multinomial_party_2020_main"))
})

test_that("read_model_summary reads a pre-election-only model's formula and coefficients, with no round estimates", {
  summary_dir <- withr::local_tempdir()
  model <- "maze_pronoun_1_by_expectation_2020_main"
  write_fake_summary(summary_dir, model)
  file.remove(file.path(summary_dir, model, c("round_estimates.rds", "round_estimates_ms.rds")))
  saveRDS(tibble(term = "she vs. he", own_expectation = 0.5, Estimate = 40, lower = 10, upper = 70),
          file.path(summary_dir, model, "expectation_estimates.rds"))

  summaries <- read_model_summary(model, summary_dir)

  expect_named(summaries, c("formula", "coefs", "expectation_estimates", "scale"))
  expect_equal(summaries$coefs$Estimate, exp(0.5))
})

test_that("read_model_summary stops for a model whose scale it doesn't know", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "recall_2020_main")

  expect_error(read_model_summary("recall_2020_main", summary_dir), "scale")
})

test_that("read_model_summary puts a categorical model's category in Term and leaves out 'overall'", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "cloze_multinomial_2020_main")
  saveRDS(tibble(term = "overall", round = factor(c("pre", "post")), Estimate = 0, lower = 0, upper = 0,
                 .category = "she vs. he"),
          file.path(summary_dir, "cloze_multinomial_2020_main", "round_estimates.rds"))

  summaries <- read_model_summary("cloze_multinomial_2020_main", summary_dir)

  expect_equal(summaries$round_estimates$Term, c("she vs. he, pre", "she vs. he, post"))
})

# The extra files model_results.Rmd saves for the supplement's model specifications.
write_fake_specification <- function(summary_dir, model) {
  write_fake_summary(summary_dir, model)
  model_dir <- file.path(summary_dir, model)
  saveRDS(tibble(prior = "normal(0, 0.5)", class = "b", coef = "", dpar = ""), file.path(model_dir, "prior.rds"))
  saveRDS(tibble(observations = 446L, items = 12L), file.path(model_dir, "data_size.rds"))
}

test_that("read_model_specification gives the formula, priors, data size and coefficients on the model's scale", {
  summary_dir <- withr::local_tempdir()
  write_fake_specification(summary_dir, "maze_pronoun_1_2020_main")

  specification <- read_model_specification("maze_pronoun_1_2020_main", summary_dir)

  expect_named(specification, c("formula", "prior", "data_size", "coefs"))
  expect_equal(specification$prior$prior, "normal(0, 0.5)")
  expect_equal(specification$data_size$observations, 446L)
  # Not exponentiated, unlike read_model_summary().
  expect_equal(specification$coefs$Estimate, 0.5)
})

test_that("read_model_specification stops if the priors or data size were not saved", {
  summary_dir <- withr::local_tempdir()
  write_fake_specification(summary_dir, "maze_pronoun_1_2020_main")
  file.remove(file.path(summary_dir, "maze_pronoun_1_2020_main", "prior.rds"))

  expect_error(read_model_specification("maze_pronoun_1_2020_main", summary_dir), "prior.rds")
})

# Pre-election models by the participant's own expectation ------------------------

test_that("expectation_estimates gives P(she | she or he) at own P(female) = .25, .5 and .75", {
  fit <- load_fit("cloze_she_by_expectation_2020")
  draws <- posterior::as_draws_df(fit, variable = c("b_Intercept", "b_p_female_10"))
  # p_female_10 = (P(female) - .5) x 10, so .25 / .5 / .75 are -2.5 / 0 / 2.5.
  expected <- map_dbl(c(-2.5, 0, 2.5), \(x) mean(plogis(draws$b_Intercept + x * draws$b_p_female_10)))

  estimates <- expectation_estimates(fit)

  expect_equal(estimates$own_expectation, c(0.25, 0.5, 0.75))
  expect_equal(estimates$term, rep("overall", 3))
  expect_equal(estimates$Estimate, expected, tolerance = 1e-8)
})

test_that("expectation_estimates gives P(they) at distance from even odds 0, .25 and .5", {
  fit <- load_fit("cloze_they_by_uncertainty_2024")
  draws <- posterior::as_draws_df(fit, variable = c("b_Intercept", "b_p_distance_10"))
  expected <- map_dbl(c(0, 2.5, 5), \(x) mean(plogis(draws$b_Intercept + x * draws$b_p_distance_10)))

  estimates <- expectation_estimates(fit)

  expect_equal(estimates$own_expectation, c(0, 0.25, 0.5))
  expect_equal(estimates$Estimate, expected, tolerance = 1e-8)
})

test_that("expectation_estimates gives each pronoun's RT in ms and the contrasts with he, at each own P(female)", {
  fit <- load_fit("maze_pronoun_1_by_expectation_2020")

  estimates <- expectation_estimates(fit)

  expect_equal(unique(estimates$term), c("he", "she", "they", "she vs. he", "they vs. he"))
  expect_equal(unique(estimates$own_expectation), c(0.25, 0.5, 0.75))
  at_half <- filter(estimates, own_expectation == 0.5)
  # Within-draw differences, so the mean contrast is the difference of the means.
  expect_equal(at_half$Estimate[at_half$term == "she vs. he"],
               at_half$Estimate[at_half$term == "she"] - at_half$Estimate[at_half$term == "he"], tolerance = 1e-8)
  # In ms, not log ms.
  expect_gt(at_half$Estimate[at_half$term == "he"], 500)
})

test_that("expectation_estimates stops for a model without an own-expectation predictor", {
  fit <- load_fit("maze_pronoun_1_2020")

  expect_error(expectation_estimates(fit), "own-expectation predictor")
})

test_that("read_model_summary reads a pre-election-only model's expectation estimates", {
  summary_dir <- withr::local_tempdir()
  model <- "cloze_she_by_expectation_2020_main"
  write_fake_summary(summary_dir, model)
  file.remove(file.path(summary_dir, model, "round_estimates.rds"))
  saveRDS(tibble(term = "overall", own_expectation = 0.5, Estimate = 0.1, lower = 0.05, upper = 0.2),
          file.path(summary_dir, model, "expectation_estimates.rds"))

  summaries <- read_model_summary(model, summary_dir)

  expect_named(summaries, c("formula", "coefs", "expectation_estimates", "scale"))
  # On the response scale already (probability or ms), so not exponentiated.
  expect_equal(summaries$expectation_estimates$Estimate, 0.1)
})

test_that("cell_estimates gives each pronoun's expected RT in ms before and after, as in round_estimates", {
  fit <- load_fit("maze_pronoun_1_2020")
  cells <- cell_estimates(fit)
  in_ms <- round_estimates(fit, "epred")

  expect_setequal(str_c(cells$term, " ", cells$round),
                  str_c(rep(c("he", "she", "they"), each = 2), " ", rep(c("pre", "post"), times = 3)))
  expect_equal(cells$Estimate[cells$term == "she" & cells$round == "post"],
               in_ms$Estimate[in_ms$term == "she" & in_ms$round == "post"], tolerance = 1e-8)
})

test_that("cell_estimates gives a categorical model's category probabilities, summing to 1 in each round", {
  fit <- load_fit("cloze_multinomial_2020")
  cells <- cell_estimates(fit)

  expect_setequal(cells$.category, c("he", "she", "they", "hedged"))
  expect_setequal(as.character(cells$round), c("pre", "post"))
  draw_sums <- cell_draws(fit, "epred") |> summarise(total = sum(value), .by = c(.draw, round))
  expect_equal(draw_sums$total, rep(1, nrow(draw_sums)), tolerance = 1e-8)
  expect_true(all(cells$lower <= cells$Estimate & cells$Estimate <= cells$upper))
})

test_that("cell_estimates gives the pronoun-2 model's four pronoun-pair cells", {
  fit <- load_fit("maze_pronoun_2_2020")
  cells <- cell_estimates(fit)

  expect_setequal(unique(cells$term), c("he–he", "she–she", "she–he", "he–she"))
  expect_equal(nrow(cells), 8)
})

test_that("read_cell_estimates reads a model's saved cell estimates and stops if they were not saved", {
  summary_dir <- withr::local_tempdir()
  dir.create(file.path(summary_dir, "maze_pronoun_1_2020_main"))
  expect_error(read_cell_estimates("maze_pronoun_1_2020_main", summary_dir), "cell_estimates")
  cells <- tibble(term = "he", round = factor("pre", levels = round_levels), Estimate = 1, lower = 0, upper = 2)
  saveRDS(cells, file.path(summary_dir, "maze_pronoun_1_2020_main", "cell_estimates.rds"))
  expect_equal(read_cell_estimates("maze_pronoun_1_2020_main", summary_dir), cells)
})
