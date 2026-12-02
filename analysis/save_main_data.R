# Saves the main session set's data as .rds files in analysis/main_data/, so
# the manuscript can read them directly instead of re-running the
# exclusions in analysis_data.R.
# Re-run after any change to the processed data or to analysis_data.R.
#
#   Rscript analysis/save_main_data.R
#
# Files: sessions, cloze (completion text and first_coref_pronoun only),
# critical_words, pronoun_regions (two words before each pronoun to three
# after, one row per word, with the session's reading speed on the log and
# ms scales), recall and expectations, each restricted to the main
# set without mazerace sessions, plus settings (the RT window and other
# thresholds the exclusions used) and exclusion_counts (sessions removed at
# each exclusion step, without mazerace).

library(dplyr)
library(tidyr)
library(readr)
library(purrr)
library(here)
source(here("analysis", "analysis_data.R"))

d <- load_analysis_data()
# Mazerace (2020 only) is a race-adjective task, not part of the paper, so
# its sessions are dropped from every table, sliders included.
main_sessions <- filter(d$sessions, session_id %in% d$session_sets$main, task != "mazerace")$session_id
# Sliders have their own set: the main set minus sessions with all sliders at 0.
main_expectation_sessions <- intersect(d$expectation_sets$main, main_sessions)

main_critical_words <- filter(d$critical_words, session_id %in% main_sessions)

expectations <- read_csv(here("combined", "expectations.csv.gz"), show_col_types = FALSE) |>
  mutate(study = as.character(study), round = factor(round, levels = round_levels))

# Word positions relative to the pronoun (0). The words before it are a
# baseline for plots; the models use 0 (Maze) or 0-3 (SPR), as in
# model_data.R's reading_rows().
region_positions <- -2:3

# The words around the pronoun of one critical sentence, one row per word.
# Every pronoun is at least the 5th word of its sentence and has at least
# three words after it, so the region never leaves the sentence.
pronoun_region_words <- function(critical_words, sentence, pronoun_flag) {
  pronoun_position <- critical_words |>
    filter(sentence_index == sentence, .data[[pronoun_flag]]) |>
    select(session_id, pronoun_word = word_index_in_sentence)
  critical_words |>
    filter(sentence_index == sentence) |>
    inner_join(pronoun_position, by = "session_id", relationship = "many-to-one") |>
    mutate(pronoun = sentence, word_position = word_index_in_sentence - pronoun_word) |>
    filter(word_position %in% region_positions) |>
    select(-pronoun_word, -is_practice, -is_pro1, -is_pro2, -race_adjective, -is_race_adjective)
}

main_data <- list(
  sessions = filter(d$sessions, session_id %in% main_sessions),
  # The other cloze coding columns (has_*, coref_*, cloze_code, nonsense
  # flags) stay in combined/cloze.csv.gz.
  cloze = d$cloze |>
    filter(session_id %in% main_sessions) |>
    select(study, round, session_id, cloze_item, prompt, response, first_coref_pronoun),
  critical_words = main_critical_words,
  pronoun_regions = bind_rows(
    pronoun_region_words(main_critical_words, 1L, "is_pro1"),
    pronoun_region_words(main_critical_words, 2L, "is_pro2")
  ) |>
    left_join(select(d$sessions, session_id, reading_speed, reading_speed_ms), by = "session_id", relationship = "many-to-one"),
  recall = filter(d$recall, session_id %in% main_sessions),
  expectations = filter(expectations, session_id %in% main_expectation_sessions),
  # For the supplement's breakdown of every cloze completion (decided
  # 2026-11-19): the main cloze sessions plus those excluded only for a
  # nonsense completion, with the completion's codes (no text) and the
  # participant's party and preference.
  cloze_breakdown = d$cloze |>
    inner_join(filter(d$sessions, task == "cloze", !excl_main_without_nonsense) |>
                 select(session_id, political_affiliation, election_pref),
               by = "session_id", relationship = "one-to-one") |>
    select(study, round, session_id, cloze_item, cloze_code, first_coref_pronoun, cloze_nonsense,
           political_affiliation, election_pref)
)

# Exclusion counts for the supplement: for each study x round x task, the
# sessions removed at each exclusion step, each session counted at the first
# step that removes it (as in descriptives.Rmd), then the main sessions
# whose sliders were all 0 (kept for the task, dropped from expectations).
# Counts only, so no rows of excluded sessions are saved.
paper_sessions <- filter(d$sessions, task != "mazerace")
first_step_counts <- paper_sessions |>
  select(study, round, task, session_id, all_of(d$step_cols)) |>
  pivot_longer(all_of(d$step_cols), names_to = "step", values_to = "flag") |>
  filter(flag) |>
  slice_min(step, by = session_id) |>
  count(study, round, task, step)
exclusion_counts <- paper_sessions |>
  count(study, round, task, name = "all_sessions") |>
  cross_join(tibble(step = d$step_cols)) |>
  left_join(first_step_counts, by = c("study", "round", "task", "step"), relationship = "one-to-one") |>
  mutate(n = coalesce(n, 0L)) |>
  pivot_wider(names_from = step, values_from = n) |>
  left_join(count(filter(paper_sessions, session_id %in% main_sessions), study, round, task, name = "kept"),
            by = c("study", "round", "task"), relationship = "one-to-one") |>
  left_join(count(filter(paper_sessions, session_id %in% main_expectation_sessions), study, round, task,
                  name = "kept_expectations"),
            by = c("study", "round", "task"), relationship = "one-to-one") |>
  mutate(sliders_all_zero = kept - kept_expectations)
stopifnot(
  !anyNA(exclusion_counts),
  all(exclusion_counts$all_sessions - rowSums(select(exclusion_counts, all_of(d$step_cols))) == exclusion_counts$kept),
  sum(exclusion_counts$kept) == length(main_sessions),
  sum(exclusion_counts$kept_expectations) == length(main_expectation_sessions)
)
main_data$exclusion_counts <- exclusion_counts

stopifnot(
  nrow(main_data$sessions) == length(main_sessions),
  setequal(main_data$sessions$session_id, main_sessions),
  # Every main session has its task's data, and every slider session its sliders.
  setequal(main_data$cloze$session_id, filter(main_data$sessions, task == "cloze")$session_id),
  setequal(unique(main_data$critical_words$session_id), filter(main_data$sessions, is_reading)$session_id),
  setequal(unique(main_data$expectations$session_id), main_expectation_sessions),
  # The breakdown's sensible completions are exactly the main cloze sessions.
  setequal(filter(main_data$cloze_breakdown, !cloze_nonsense)$session_id, main_data$cloze$session_id),
  !anyNA(main_data$cloze_breakdown$cloze_code),
  # Every reading session has every region word for both pronouns, and a
  # reading speed.
  nrow(main_data$pronoun_regions) == 2 * length(region_positions) * length(unique(main_critical_words$session_id)),
  all(count(main_data$pronoun_regions, session_id, pronoun, word_position)$n == 1),
  !anyNA(main_data$pronoun_regions$reading_speed),
  !anyNA(main_data$pronoun_regions$reading_speed_ms)
)

out_dir <- here("analysis", "main_data")
dir.create(out_dir, showWarnings = FALSE)
iwalk(main_data, \(df, table) {
  saveRDS(df, file.path(out_dir, paste0(table, ".rds")))
  sessions_note <- if ("session_id" %in% names(df)) str_c(", ", n_distinct(df$session_id), " sessions") else ""
  message(table, ".rds: ", nrow(df), " rows", sessions_note)
})
saveRDS(d$settings, file.path(out_dir, "settings.rds"))
