# Closed-day export rows for native R and the browser. Recording only
# reads completed visits, ledger postings, contacts and outlet tallies.
# File formats, storage and run controls belong to the calling runtime.

fm_days <- function(d) data.frame(day=d, week=week_of(d), weekday=DAYS[dow_of(d)])

fm_calendar <- function(w, offset=0L, carried=NULL, sent=character(), coupons=list(), previous=NULL) {
  rows <- list()
  add <- function(days, kind, entry, brand="") {
    if (!length(days)) return()
    rows[[length(rows)+1L]] <<- data.frame(fm_days(days), brand=brand, kind=kind,
                                           id=entry$id, name=entry$name)
  }
  for (e in w$demand_events)
    add(which(demand_multipliers(list(e),w$season_days)!=1), "demand_event", e)
  curve <- world_defaults(w)$season_curve
  launch <- max(0L,min(w$season_days,launch_end(curve,previous)-offset))
  add(seq_len(launch), "season_launch", list(id="season_launch",name="Season launch"))
  # An inherited coupon is still active, but its send is in a prior period.
  for (o in coupons)
    add(seq_len(min(o$terms$to,w$season_days)), "offer", o$terms, w$brands[[o$brand]]$name)
  for (i in seq_along(w$brands)) {
    b <- w$brands[[i]]
    for (j in seq_along(b$range)) {
      p <- b$range[[j]]
      if (is.null(carried) || !carried[i,j]) add(p$day, "drop", p, b$name)
    }
    for (kind in c("markdown","replenishment","promotion","offer")) {
      entries <- b$calendar[[if (kind=="replenishment") kind else paste0(kind,"s")]]
      for (e in entries) {
        if (kind == "offer" && paste(b$id,e$id,sep=":") %in% sent) next
        d <- entry_days(e$from, min(e$to,w$season_days), unlist(e$weekdays))
        add(d,kind,e,b$name)
      }
    }
  }
  if (!length(rows)) return(data.frame(day=integer(),week=integer(),weekday=character(),
    brand=character(),kind=character(),id=character(),name=character()))
  out <- do.call(rbind, rows)
  out[order(out$day),,drop=FALSE]
}

fm_decimals <- function(rows) {
  # Preserve every binary64 price through a decimal CSV round trip.
  # Rounding belongs at the final, independently published aggregate.
  for (key in names(rows)) {
    x <- rows[[key]]
    if (is.double(x) && any(x!=trunc(x),na.rm=TRUE)) {
      rows[[key]] <- ifelse(is.na(x), NA_character_, sprintf("%.17g",x))
    }
  }
  rows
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
    economic_class=mk$hh$economic_class[dv$hh[v]],series_day=series_day(i),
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
  visits$first_line_id <- ledger_line(visits$first_line_id)
  visits$last_line_id <- ledger_line(visits$last_line_id)
  ids <- closed$today$returned
  n <- length(ids)
  if (!n) return(visits)
  L <- ledger_view(ids)
  hh <- mk$hh
  refunds <- data.frame(event_id=paste0("r:",ledger_line(ids)),event_type="refund",
    household_id=L$hh,day=L$ret_day,home_district=fm_area(hh$area[L$hh]),segment=SEGMENTS$id[hh$segment[L$hh]],
    economic_class=hh$economic_class[L$hh],series_day=series_day(L$ret_day),
    outlets[L$outlet,,drop=FALSE],loyalty_tier=fm_tiers(L$brand,ledger$sale_tier[ids]),
    visit_id=NA_integer_,outcome=NA_integer_,visits=0L,paid_visits=0L,units=0L,full_price_value=0,
    discount=0,gross_spend=0,returns_units=1L,return_amount=L$paid,net_spend=-L$paid,delivery_charges=0,
    sale_day=L$day,sale_visit_id=ledger$sale_visit[ids],first_line_id=ledger_line(ids),last_line_id=ledger_line(ids),
    return_store_id=c(":post",STORES$id)[L$ret_store+1L],return_batch=closed$today$refund_batch,
    row.names=NULL)
  rbind(visits,refunds)
}

# One compact row per contact. Sequence breaks ties within a morning phase.
fm_touches <- function(closed) {
  rows <- list()
  add <- function(h,b,k,offer,seq) {
    if (length(h)) rows[[length(rows)+1L]] <<- data.frame(h=h,b=b,k=k,offer=offer,seq=seq)
  }
  for (o in which(OFFERS$from==closed$day)) {
    recipients <- ofr$members[[o]][ofr$sent[[o]]]
    add(recipients,OFFERS$brand[o],0L,o,o)
  }
  hits <- closed$today$ad_hits
  for (j in seq_along(hits)) {
    add(hits[[j]],(j-1L) %% N_BRANDS + 1L,(j-1L) %/% N_BRANDS + 1L,0L,nrow(OFFERS)+j)
  }
  if (length(rows)) do.call(rbind,rows) else
    data.frame(h=integer(),b=integer(),k=integer(),offer=integer(),seq=integer())
}

fm_contact_key <- function(h,b,i) ((as.double(h)-1)*N_BRANDS+b-1)*SEASON_DAYS+i

fm_paid <- function(closed) {
  i <- closed$day
  v <- closed$d
  p <- which(!v$ret & v$outcome==1L)
  p <- p[order(v$outcome_at[p],p)]
  data.frame(key=fm_contact_key(v$hh[p],v$brand[p],i),day=rep.int(i,length(p)),visit=p)
}

fm_purchase_index <- function(purchases) {
  p <- do.call(rbind,purchases)
  # All morning contacts precede all paid visits. The first checkout of
  # the day closes its path, even if the household buys again that day.
  p <- p[!duplicated(p$key),,drop=FALSE]
  p[order(p$key),,drop=FALSE]
}

fm_exposures <- function(x,i,p) {
  idx <- findInterval(fm_contact_key(x$h,x$b,i)-1,p$key)+1L
  target <- p$key[idx]
  valid <- !is.na(target) & target<=fm_contact_key(x$h,x$b,SEASON_DAYS)
  idx[!valid] <- NA_integer_
  next_day <- p$day[idx]
  brand <- BRANDS$id[x$b]
  data.frame(household_id=x$h,day=rep.int(i,nrow(x)),
    brand_id=brand,brand=BRANDS$name[x$b],
    channel=c("email_offer",CHANNEL_IDS)[x$k+1L],
    offer_id=c(NA_character_,OFFERS$id)[x$offer+1L],
    offer_name=c(NA_character_,OFFERS$name)[x$offer+1L],
    phase=ifelse(x$offer>0L,"offer","paid"),sequence=x$seq,
    journey_id=if (nrow(x)) paste(x$h,brand,ifelse(valid,next_day,"end"),sep=":") else character(),
    conversion=as.integer(valid),conversion_day=next_day,conversion_visit_id=p$visit[idx])
}
