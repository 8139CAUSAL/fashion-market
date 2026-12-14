fm_events <- function(w) {
  n <- w$season_days
  events <- w$demand_events
  ans <- fm_days(seq_len(n))
  ans$multiplier <- demand_multipliers(events, n)
  for (e in events) {
    key <- e$id
    if (key %in% names(ans)) key <- paste0("event:", key)
    ans[[key]] <- demand_multipliers(list(e), n)
  }
  ans
}
