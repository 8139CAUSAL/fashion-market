# The browser has no native filesystem. Keep the completed visits and
# compact household IDs, then format one closed day at a time on download.
# The native CLI streams the same model/exports.R rows directly to disk.
browser_resume <- function(path, draft, layouts) {
  checked <- world_check_file(draft,layouts)
  if (length(checked$problems)) return(checked$problems)
  w <- world_parse(checked$text)
  state <- read_checkpoint(path)
  check_series(state,w)
  w$seed <- state$seed
  world_install(w)
  browser_setup(state)
  list()
}

browser_setup <- function(parent=NULL) {
  setup(record_sales=TRUE, parent=parent)
  log <- new.env(parent=emptyenv())
  log$done <- 0L
  log$coupons <- lapply(parent$coupons, function(o) o[c("brand","terms")])
  log$first <- ledger$prior + 1L
  log$outlets <- fm_outlets()
  log$transactions <- log$hits <- log$purchases <- vector("list", SEASON_DAYS)
  browser_log <<- log
  invisible(TRUE)
}

browser_tick <- function() {
  over <- go()
  log <- browser_log
  if (!is.null(prev) && prev$day > log$done) {
    i <- prev$day
    stopifnot(i==log$done+1L, i==days_complete())
    log$transactions[[i]] <- fm_transactions(prev,log$outlets,log$first)
    log$first <- ledger$today
    log$purchases[[i]] <- fm_paid(prev)
    log$hits[i] <- list(prev$today$ad_hits)
    log$done <- i
  }
  over
}

browser_export_days <- function(kind) {
  log <- browser_log
  if (kind=="calendar") return(1L)
  if (log$done < 1L) stop("Finish a day before downloading results.")
  if (kind=="exposures") {
    if (log$done != SEASON_DAYS) stop("Finish the season to label exposure journeys.")
    if (is.null(log$index)) log$index <- fm_purchase_index(log$purchases)
  }
  log$done
}

browser_csv_day <- function(kind,i) {
  log <- browser_log
  rows <- switch(kind,
    calendar=fm_calendar(WORLD,series_offset,opening_products,already_sent,log$coupons,launch_until),
    stores=fm_stores(i,log$outlets),
    transactions=log$transactions[[i]],
    exposures={
      # ofr keeps the actual members and sent flags for every draw.
      closed <- list(day=i,today=list(ad_hits=log$hits[[i]]))
      fm_exposures(fm_touches(closed),i,log$index)
    },
    stop("Unknown export"))
  write.table(fm_decimals(rows),file="/world/day.csv",sep=",",row.names=FALSE,
              col.names=i==1L,na="",qmethod="double")
}
