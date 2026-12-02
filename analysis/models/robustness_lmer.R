# Robustness to stricter exclusions: the pronoun-1 RT models refit on the
# strictest session set (high_attention_task_first in analysis_data.R), as
# quick lmer approximations (placeholder for brms refits; decided 2026-11-20).
#
#   Rscript analysis/models/robustness_lmer.R
#
# Outputs, in analysis/models/robustness/ (not in summary/, which holds one
# folder per brms model):
#   strictest_set_steps.rds  Maze and SPR sessions the strictest set removes
#                            from the main set, by criterion (each session
#                            counted at the first criterion that removes it)
#   robustness_lmer.rds      one row per task x
# study x set x term: the pronoun x round interactions on the log-RT scale
# (Estimate, SE, Wald 95% interval, z), the rows and sessions fitted, and
# whether the fit was singular.
#
# Each set's rows come from prepare_fit(), as for the brms fits, so the data
# (RT window, Maze first-try accuracy, speed_c centered within the fitted data)
# are the same; only the model differs. lmer has by-item random intercepts
# only (the brms models have by-item slopes too), so its intervals are
# narrower than the brms ones would be: a z near 2 here is weaker than it looks.
# The main-set row is there to compare with the brms coefficients.

library(lme4)
source(here::here("analysis", "models", "fit_model.R"))

# Main is fitted only to check against the brms models (same rows, similar
# estimates); the supplement reports the strictest set.
robustness_sets <- c("main", "high_attention_task_first")
robustness_specs <- c(maze = "maze_pronoun_1", spr = "spr_pronoun_1")
interaction_terms <- c("pronoun_1she:round_c" = "she vs. he x round", "pronoun_1they:round_c" = "they vs. he x round")
lmer_formula <- log(rt) ~ pronoun_1 * round_c + speed_c + (1 | item)

fit_lmer <- function(task, study, set, model_data) {
  df <- prepare_fit(robustness_specs[[task]], study, set, model_data)$data
  if (!identical(levels(df$pronoun_1)[1], "he")) stop("Expected he as pronoun_1's reference level")
  fit <- lmer(lmer_formula, data = df)
  # A singular fit (item variance estimated at 0) is recorded, not an error:
  # its fixed effects are those of the model without item intercepts. Any
  # other convergence message stops.
  other_messages <- setdiff(fit@optinfo$conv$lme4$messages, "boundary (singular) fit: see help('isSingular')")
  if (length(other_messages) > 0) {
    stop(task, " ", study, " ", set, ": lmer convergence: ", str_flatten(other_messages, "; "))
  }
  coefs <- summary(fit)$coefficients
  missing <- setdiff(names(interaction_terms), rownames(coefs))
  if (length(missing) > 0) stop(task, " ", study, " ", set, ": no coefficient ", str_flatten_comma(missing))
  tibble(task, study, set, rows = nrow(df), sessions = n_distinct(df$session_id), singular = isSingular(fit),
         term = unname(interaction_terms), Estimate = coefs[names(interaction_terms), "Estimate"],
         SE = coefs[names(interaction_terms), "Std. Error"]) |>
    mutate(lower = Estimate - 1.96 * SE, upper = Estimate + 1.96 * SE, z = Estimate / SE)
}

# The strictest set's criteria beyond main, in order: high_attention's three
# (analysis_data.R), then task first.
strictest_criteria <- c(
  comprehension_wrong = "A comprehension question answered wrong",
  word_outside_window = "A critical-trial word outside the RT window",
  sliders_all_zero = "Event sliders all at 0",
  sliders_first = "Event sliders before the reading task"
)
d <- load_analysis_data()
reading_main <- d$sessions |>
  filter(session_id %in% d$session_sets$main, task %in% names(robustness_specs)) |>
  mutate(comprehension_wrong = !comprehension_correct, word_outside_window = any_word_outside_window,
         sliders_first = task_order != "task_first",
         removed_by = case_when(comprehension_wrong ~ "comprehension_wrong", word_outside_window ~ "word_outside_window",
                                sliders_all_zero ~ "sliders_all_zero", sliders_first ~ "sliders_first",
                                .default = "kept"))
if (anyNA(reading_main$removed_by)) stop("A session's strictest-set criteria are missing")
kept_ids <- filter(reading_main, removed_by == "kept")$session_id
expected_ids <- filter(d$sessions, session_id %in% d$session_sets$high_attention_task_first,
                       task %in% names(robustness_specs))$session_id
if (!setequal(kept_ids, expected_ids)) stop("The criteria here don't reproduce the high_attention_task_first set")
strictest_set_steps <- reading_main |>
  mutate(step = factor(removed_by, levels = c(names(strictest_criteria), "kept"))) |>
  count(study, round, task, step, .drop = FALSE)

model_data_by_set <- map(set_names(robustness_sets), build_model_data)
results <- expand_grid(task = names(robustness_specs), study = studies_to_fit, set = robustness_sets) |>
  pmap(\(task, study, set) fit_lmer(task, study, set, model_data_by_set[[set]])) |>
  list_rbind() |>
  mutate(set = factor(set, levels = robustness_sets))

# Checks: the main set fits the same rows as the brms models, and every
# stricter set fits fewer rows than main.
brms_sizes <- expand_grid(task = names(robustness_specs), study = studies_to_fit) |>
  mutate(brms_rows = map2_int(task, study, \(task, study) {
    path <- here("analysis", "models", "summary", str_c(robustness_specs[[task]], "_", study, "_main"), "data_size.rds")
    if (!file.exists(path)) stop("No saved data size ", path, " (knit model_results.Rmd)")
    read_rds(path)$observations
  }))
main_rows <- results |> filter(set == "main") |> distinct(task, study, rows) |> inner_join(brms_sizes, by = c("task", "study"))
if (nrow(main_rows) != nrow(brms_sizes) || any(main_rows$rows != main_rows$brms_rows)) {
  stop("lmer main-set rows differ from the brms fits' rows")
}
stricter_rows <- results |> filter(set != "main") |> distinct(task, study, set, rows) |>
  inner_join(distinct(main_rows, task, study, main = rows), by = c("task", "study"))
if (any(stricter_rows$rows >= stricter_rows$main)) stop("A stricter set fits as many rows as main")

write_rds(strictest_set_steps, here("analysis", "models", "robustness", "strictest_set_steps.rds"))
write_rds(results, here("analysis", "models", "robustness", "robustness_lmer.rds"))
print(strictest_set_steps, n = Inf)
print(select(results, task, study, set, sessions, singular, term, Estimate, lower, upper, z), n = Inf)
