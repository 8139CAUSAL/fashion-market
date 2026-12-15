# The caller passes the snapshot made by finish_day(), including day one
# and the final day. The next day's opening has already run on most calls.
fm_recorder <- function(a,dir) {
  last <- 0L
  first <- ledger$prior + 1L
  outlets <- if (isTRUE(a$stores) || isTRUE(a$customers)) fm_outlets()
  if (isTRUE(a$exposures)) paths <- fm_paths(dir)
  close_day <- function(closed) {
    i <- closed$day
    if (i != last+1L || i != days_complete()) stop("Unexpected close for day ",i)
    if (isTRUE(a$stores)) fm_append(fm_stores(i,outlets),file.path(dir,"stores.csv"))
    if (isTRUE(a$customers)) {
      rows <- fm_transactions(closed,outlets,first)
      fm_append(rows,file.path(dir,"transactions.csv"))
      first <<- ledger$today
    }
    if (isTRUE(a$exposures)) paths$record(closed)
    last <<- i
  }
  finish <- function() {
    if (last != SEASON_DAYS) stop("Incomplete season")
    if (isTRUE(a$exposures)) paths$finish()
  }
  list(close_day=close_day,finish=finish)
}

fm_append <- function(rows,path) {
  exists <- file.exists(path)
  if (!nrow(rows) && exists) return(invisible())
  data.table::fwrite(fm_decimals(rows), path, append=exists, col.names=!exists, nThread=1L)
}
