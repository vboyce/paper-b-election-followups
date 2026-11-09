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
source(here("analysis", "models", "model_summaries.R"))

load_fit <- function(label) {
  path <- here("analysis", "models", "fits", paste0(label, "_main.rds"))
  skip_if_not(file.exists(path), paste("needs the fitted model", path))
  readRDS(path)
}

# Integration ------------------------------------------------------------------

test_that("round_estimates splits a pronoun effect into pre, post and post - pre", {
  fit <- load_fit("maze_pronoun_1_2020")
  b <- fixef(fit)[, "Estimate"]

  she <- round_estimates(fit) |> filter(term == "she vs. he")

  expect_equal(as.character(she$round), c("pre", "post", "post - pre"))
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

  expect_setequal(unique(estimates$term), c("Intercept", "pronoun_2_c", "mismatch_c", "pronoun_2_c:mismatch_c"))
  expect_equal(mismatch$Estimate[mismatch$round == "post - pre"], b[["mismatch_c:round_c"]], tolerance = 1e-8)
  expect_equal(mismatch$Estimate[mismatch$round == "pre"],
               b[["mismatch_c"]] - 0.5 * b[["mismatch_c:round_c"]], tolerance = 1e-8)
})

test_that("round_estimates holds the speed covariate at 0 in the shifted-lognormal SPR model", {
  fit <- load_fit("spr_pronoun_1_2020")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  she <- filter(estimates, term == "she vs. he")
  he <- filter(estimates, term == "he")

  expect_equal(unique(estimates$term), c("he", "she", "they", "she vs. he", "they vs. he"))
  expect_equal(she$Estimate[she$round == "post - pre"], b[["pronoun_1she:round_c"]], tolerance = 1e-8)
  expect_equal(he$Estimate[he$round == "pre"], b[["Intercept"]] - 0.5 * b[["round_c"]], tolerance = 1e-8)
})

test_that("round_estimates names categorical outcomes and matches their coefficients", {
  fit <- load_fit("cloze_multinomial_2024")
  b <- fixef(fit)[, "Estimate"]

  estimates <- round_estimates(fit)
  they <- filter(estimates, .category == "they vs. he")

  expect_setequal(unique(estimates$.category), c("she vs. he", "they vs. he", "hedged vs. he"))
  expect_equal(they$term, rep("overall", 3))
  expect_equal(they$Estimate[they$round == "post - pre"], b[["muthey_round_c"]], tolerance = 1e-8)
  expect_equal(they$Estimate[they$round == "pre"],
               b[["muthey_Intercept"]] - 0.5 * b[["muthey_round_c"]], tolerance = 1e-8)
  she <- filter(estimates, .category == "she vs. he")
  expect_equal(she$Estimate[she$round == "post - pre"], b[["mushe_round_c"]], tolerance = 1e-8)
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

# Two draws of the coefficients of rt ~ x_c * round_c, as named in brms (without "b_").
coef_draws <- tibble(.draw = 1:2, Intercept = c(1000, 1100), x_c = c(40, 60),
                     round_c = c(10, -10), `x_c:round_c` = c(20, 30))

test_that("effect_draws gives each effect before and after the election from its round_c interaction", {
  effects <- effect_draws(coef_draws)

  x_draw_1 <- filter(effects, term == "x_c", .draw == 1)
  expect_equal(x_draw_1$value[x_draw_1$round == "pre"], 40 - 0.5 * 20)
  expect_equal(x_draw_1$value[x_draw_1$round == "post"], 40 + 0.5 * 20)
  intercept_draw_2 <- filter(effects, term == "Intercept", .draw == 2)
  expect_equal(intercept_draw_2$value[intercept_draw_2$round == "post"], 1100 + 0.5 * -10)
  expect_setequal(unique(effects$term), c("Intercept", "x_c"))
})

test_that("effect_draws stops if an effect has no round_c interaction", {
  expect_error(effect_draws(select(coef_draws, -`x_c:round_c`)), "x_c:round_c")
})

test_that("cell_labels names centered pronoun-2 cells by their pronoun pair", {
  grid <- tibble(pronoun_2_c = c(-0.5, -0.5, 0.5, 0.5), mismatch_c = c(-0.5, 0.5, -0.5, 0.5))

  expect_equal(cell_labels(grid), c("he–he", "she–he", "she–she", "he–she"))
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

test_that("effect_draws leaves out covariates, which have no round_c interaction", {
  with_speed <- mutate(coef_draws, speed_c = c(1.3, 1.4))

  effects <- effect_draws(with_speed, covariates = "speed_c")

  expect_setequal(unique(effects$term), c("Intercept", "x_c"))
})

# Saved summaries --------------------------------------------------------------

# A summary folder like those model_results.Rmd writes, with made-up contents.
write_fake_summary <- function(summary_dir, model) {
  model_dir <- file.path(summary_dir, model)
  dir.create(model_dir, recursive = TRUE)
  saveRDS(brmsformula(rt ~ pronoun_1 * round_c), file.path(model_dir, "formula.rds"))
  saveRDS(tibble(Term = "Intercept", Estimate = 1206.347, lower = 1120.453, upper = 1303.883),
          file.path(model_dir, "coefs.rds"))
  saveRDS(tibble(term = "she vs. he", round = factor("pre"), Estimate = 516.123, lower = 304.4, upper = 738.9),
          file.path(model_dir, "round_estimates.rds"))
}

test_that("print_model_summary prints the formula, coefficients and round estimates", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")

  printed <- capture.output(print_model_summary("maze_pronoun_1_2020_main", summary_dir))

  expect_true(any(grepl("rt ~ pronoun_1 * round_c", printed, fixed = TRUE)))
  expect_true(any(grepl("^\\s*1\\s+Intercept\\s+1206.35\\s+1120.45\\s+1303.88", printed)))
  expect_true(any(grepl("^\\s*1\\s+she vs. he, pre\\s+516.12\\s+304.4\\s+738.9", printed)))
})

test_that("read_model_summary labels each round estimate's Term by term and round, for picking rows by number", {
  summary_dir <- withr::local_tempdir()
  write_fake_summary(summary_dir, "maze_pronoun_1_2020_main")

  summaries <- read_model_summary("maze_pronoun_1_2020_main", summary_dir)

  expect_named(summaries, c("formula", "coefs", "round_estimates", "scale"))
  expect_equal(names(summaries$round_estimates)[1:4], c("Term", "Estimate", "lower", "upper"))
  expect_equal(summaries$round_estimates$Term, "she vs. he, pre")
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

test_that("read_model_summary exponentiates log-odds (cloze) and log (SPR) models, not Maze", {
  summary_dir <- withr::local_tempdir()
  for (model in c("maze_pronoun_1_2020_main", "spr_pronoun_1_2020_main", "cloze_she_vs_he_2020_main")) {
    write_fake_summary(summary_dir, model)
  }

  maze <- read_model_summary("maze_pronoun_1_2020_main", summary_dir)
  spr <- read_model_summary("spr_pronoun_1_2020_main", summary_dir)
  cloze <- read_model_summary("cloze_she_vs_he_2020_main", summary_dir)

  expect_equal(maze$coefs$Estimate, 1206.347)
  expect_equal(spr$coefs$upper, exp(1303.883))
  expect_equal(cloze$round_estimates[, c("Estimate", "lower", "upper")],
               tibble(Estimate = exp(516.123), lower = exp(304.4), upper = exp(738.9)))
  expect_match(cloze$scale, "odds ratio")
  expect_match(maze$scale, "ms")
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
