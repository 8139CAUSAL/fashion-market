fm_days <- function(d) data.frame(day=d, week=week_of(d), weekday=DAYS[dow_of(d)])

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

fm_calendar <- function(w) {
  rows <- list()
  add <- function(days, kind, entry, brand="") {
    if (!length(days)) return()
    rows[[length(rows)+1L]] <<- data.frame(fm_days(days), brand=brand, kind=kind,
                                           id=entry$id, name=entry$name)
  }
  for (e in w$demand_events)
    add(which(demand_multipliers(list(e),w$season_days)!=1), "demand_event", e)
  add(seq_len(min(14,w$season_days)), "season_launch", list(id="season_launch",name="Season launch"))
  for (b in w$brands) {
    for (p in b$range) add(p$day, "drop", p, b$name)
    for (kind in c("markdown","replenishment","promotion","offer")) {
      entries <- b$calendar[[if (kind=="replenishment") kind else paste0(kind,"s")]]
      for (e in entries) {
        d <- entry_days(e$from, e$to, unlist(e$weekdays))
        add(d,kind,e,b$name)
      }
    }
  }
  out <- do.call(rbind, rows)
  out[order(out$day),,drop=FALSE]
}
