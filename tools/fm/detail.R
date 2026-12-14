# The caller passes the snapshot made by finish_day(), including day one
# and the final day. The next day's opening has already run on most calls.
fm_recorder <- function(a,dir) {
  last <- 0L
  first <- 1L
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
  # Preserve every binary64 price through a decimal CSV round trip.
  # Rounding belongs at the final, independently published aggregate.
  for (key in names(rows)) {
    x <- rows[[key]]
    if (is.double(x) && any(x!=trunc(x),na.rm=TRUE)) {
      rows[[key]] <- ifelse(is.na(x), NA_character_, sprintf("%.17g",x))
    }
  }
  data.table::fwrite(rows, path, append=exists, col.names=!exists, nThread=1L)
}

# Colons cannot occur in world IDs. Home area and selling district are independent.
fm_area <- function(index) c(":outside",AREAS$id)[index+1L]

fm_outlets <- function() {
  b <- OUTLET_BRAND
  data.frame(brand_id=BRANDS$id[b],brand=BRANDS$name[b],
    store_id=c(STORES$id,paste0("online:",BRANDS$id)),
    district=c(fm_area(STORES$area),rep(":online",N_BRANDS)),
    channel=ifelse(OUTLET_ONLINE,"online","store"))
}

fm_stores <- function(i, outlets) {
  include <- c(rep(TRUE,N_STORES),ONLINE$on)
  total <- function(key) apply(tally[[key]][i,,,drop=FALSE],3,sum)
  physical <- function(key) c(tally[[key]][i,],numeric(N_BRANDS))
  online <- function(key) c(numeric(N_STORES),tally[[key]][i,])
  visits <- apply(tally$visits[i,,,,drop=FALSE],3,sum)
  paid <- apply(tally$visits[i,,,1,drop=FALSE],3,sum)
  gross <- total("sales")
  refunds <- tally$refunds[i,]
  lost <- tally$ret_lost_cost[i,]
  rows <- data.frame(fm_days(rep(i,N_OUTLETS)),outlets,
    visits=visits,paid_visits=paid,receipts=paid * !OUTLET_ONLINE,online_orders=paid * OUTLET_ONLINE,
    units=total("units"),full_price_value=total("full"),gross_sales=gross,
    returns_units=tally$ret_units[i,],returns_value=refunds,net_sales=gross-refunds,
    cost_of_goods=total("cogs")-tally$ret_back_cost[i,]-lost,returns_written_off_at_cost=lost,
    staff_cost=physical("staff_cost"),logistics=physical("logistics"),
    online_fulfilment=online("fulfilment"),online_shipping=online("shipping"),delivery_charges=online("delivery"))
  rows[include,,drop=FALSE]
}

fm_tiers <- function(b,tier) {
  ids <- matrix(NA_character_,N_BRANDS,MAX_TIERS)
  for (k in seq_len(N_BRANDS)) ids[k,seq_len(TIER_N[k])] <- TIER_IDS[[k]]
  ids[cbind(b,tier)]
}

fm_visits <- function(closed,outlets) {
  dv <- closed$d
  v <- which(!dv$ret & dv$outcome>0L)
  i <- rep.int(closed$day,length(v))
  paid <- dv$outcome[v]==1L
  data.frame(event_id=sprintf("v:%d:%d",i,v),event_type=ifelse(paid,"purchase","visit"),
    household_id=dv$hh[v],day=i,home_district=fm_area(dv$area[v]),segment=SEGMENTS$id[dv$seg[v]],
    outlets[dv$outlet[v],,drop=FALSE],loyalty_tier=fm_tiers(dv$brand[v],dv$tier[v]),
    visit_id=v,outcome=dv$outcome[v],visits=rep.int(1L,length(v)),paid_visits=as.integer(paid),
    units=dv$units[v],full_price_value=dv$full_value[v],discount=dv$full_value[v]-dv$sales[v],
    gross_spend=dv$sales[v],returns_units=integer(length(v)),return_amount=numeric(length(v)),
    net_spend=dv$sales[v],delivery_charges=dv$delivery[v],sale_day=ifelse(paid,i,NA_integer_),
    sale_visit_id=ifelse(paid,v,NA_integer_),first_line_id=rep(NA_integer_,length(v)),
    last_line_id=rep(NA_integer_,length(v)),return_store_id=rep(NA_character_,length(v)),
    return_batch=rep(NA_integer_,length(v)),row.names=NULL)
}

fm_transactions <- function(closed,outlets,first) {
  visits <- fm_visits(closed,outlets)
  # settle_sale writes all units in each basket consecutively.
  if (first < ledger$today) {
    ids <- seq.int(first,ledger$today-1L)
    v <- ledger$sale_visit[ids]
    paid <- which(visits$paid_visits==1L)
    start <- ids[match(visits$visit_id[paid],v)]
    visits$first_line_id[paid] <- start
    visits$last_line_id[paid] <- start+visits$units[paid]-1L
  }
  ids <- closed$today$returned
  n <- length(ids)
  if (!n) return(visits)
  L <- ledger_view(ids)
  hh <- mk$hh
  refunds <- data.frame(event_id=paste0("r:",ids),event_type="refund",
    household_id=L$hh,day=L$ret_day,home_district=fm_area(hh$area[L$hh]),segment=SEGMENTS$id[hh$segment[L$hh]],
    outlets[L$outlet,,drop=FALSE],loyalty_tier=fm_tiers(L$brand,ledger$sale_tier[ids]),
    visit_id=NA_integer_,outcome=NA_integer_,visits=0L,paid_visits=0L,units=0L,full_price_value=0,
    discount=0,gross_spend=0,returns_units=1L,return_amount=L$paid,net_spend=-L$paid,delivery_charges=0,
    sale_day=L$day,sale_visit_id=ledger$sale_visit[ids],first_line_id=ids,last_line_id=ids,
    return_store_id=c(":post",STORES$id)[L$ret_store+1L],return_batch=closed$today$refund_batch,
    row.names=NULL)
  rbind(visits,refunds)
}
