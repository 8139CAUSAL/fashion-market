# Only a single day's contacts and the season's paid visit keys need to be
# in memory. Labels look forward, never feed back into today's decisions.
fm_paths <- function(dir) {
  spool <- file.path(dir,sprintf(".touch-%03d.rds",seq_len(SEASON_DAYS)))
  purchases <- vector("list", SEASON_DAYS)
  record <- function(closed) {
    i <- closed$day
    saveRDS(fm_touches(closed),spool[i],compress=FALSE)
    purchases[[i]] <<- fm_paid(closed)
  }
  finish <- function() {
    p <- fm_purchase_index(purchases)
    for (i in seq_along(spool)) {
      x <- readRDS(spool[i])
      unlink(spool[i])
      fm_append(fm_exposures(x,i,p),file.path(dir,"exposures.csv"))
    }
  }
  list(record=record,finish=finish)
}
