# Independent checks against the still-installed season. No exporter helpers.
check_exports <- function(dir, corrupt="") {
  # On platforms with 64-bit long double, read.csv can lose one ULP on
  # 17-digit decimals (including half-cent boundaries). Use a strtod reader.
  read <- function(f) {
    result <- read.csv(file.path(dir,f),check.names=FALSE,na.strings="",comment.char="",
                       colClasses="character")
    labels <- c("event_id","event_type","home_district","segment","economic_class","brand","brand_id","family",
                "store_id","district","channel","loyalty_tier","return_store_id","weekday")
    for (field in setdiff(names(result),labels)) {
      value <- result[[field]]
      if (!length(value) || all(is.na(value))) result[[field]] <- rep(NA_real_,length(value))
      else if (any(grepl("[.eE]",value))) {
        value[is.na(value)] <- "null"
        result[[field]] <- jsonlite::fromJSON(paste0("[",paste(value,collapse=","),"]"))
      } else result[[field]] <- as.numeric(value)
    }
    result
  }
  s <- read("stores.csv")
  x <- read("transactions.csv")
  a <- read("export.csv")
  if (corrupt=="cent") s$net_sales[1] <- s$net_sales[1]+0.01
  if (corrupt=="duplicate") x <- rbind(x,x[which(x$event_type=="refund")[1],])
  D <- SEASON_DAYS
  ids <- c(STORES$id,paste0("online:",BRANDS$id))
  incl <- c(rep(TRUE,N_STORES),ONLINE$on)
  so <- match(s$store_id,ids)
  xo <- match(x$store_id,ids)
  district <- c(c(":outside",AREAS$id)[STORES$area+1L],rep(":online",N_BRANDS))
  if (anyDuplicated(x$event_id)) stop("Duplicate event ID")
  stopifnot(nrow(a)==D*N_BRANDS,all(a$day==rep(seq_len(D),each=N_BRANDS)),
            all(a$brand==rep(trimws(BRANDS$name),D)),
            nrow(s)==D*sum(incl),all(so==rep(which(incl),D)),
            all(s$day==rep(seq_len(D),each=sum(incl))),
            all(s$brand_id==BRANDS$id[OUTLET_BRAND[so]]),all(s$weekday==DAYS[dow_of(s$day)]),
            all(s$week==week_of(s$day)),all(s$channel==ifelse(OUTLET_ONLINE[so],"online","store")),
            all(s$district==district[so]),all(x$district==district[xo]),
            all(x$channel==ifelse(OUTLET_ONLINE[xo],"online","store")),
            all(x$brand_id==BRANDS$id[OUTLET_BRAND[xo]]),all(x$day %in% seq_len(D)),
            all(x$home_district==c(":outside",AREAS$id)[mk$hh$area[x$household_id]+1L]),
            all(x$series_day==series_offset+x$day),
            all(x$economic_class==mk$hh$economic_class[x$household_id]),
            all(x$segment==SEGMENTS$id[mk$hh$segment[x$household_id]]))
  sk <- paste("day",s$day,"brand",s$brand_id,"outlet",s$store_id)
  ak <- paste("day",a$day,"brand",rep(BRANDS$id,D),"outlet all")
  test <- function(key,metric,want,got,count=FALSE,published=FALSE) {
    stopifnot(length(want)==length(got))
    if (!length(want)) return(invisible())
    wrong <- is.na(want)|is.na(got)
    if (count) wrong <- wrong | want!=got else {
      if (!published) wrong <- wrong | abs(want-got)>1e-7
      wrong <- wrong | round(round(want,2)*100)!=round(round(got,2)*100)
    }
    if (any(wrong)) {
      j <- which(wrong)[1]
      stop(sprintf("%s %s expected %.17g actual %.17g delta %.17g",key[j],metric,want[j],got[j],got[j]-want[j]))
    }
  }
  # Replicate the native sum order from raw visit events: bin first, then
  # home areas in map order. Reconstruct individual refund postings separately.
  idx <- cbind(s$day,so)
  metric <- function(f,y,count=FALSE) test(sk,f,y[idx],s[[f]],count)
  visits <- x$visits==1
  paid <- x$paid_visits==1
  refunds <- x$event_type=="refund"
  stopifnot(all(visits==!refunds),all(x$returns_units==as.integer(refunds)),
            all(paid==(x$event_type=="purchase")),all(x$net_spend==x$gross_spend-x$return_amount),
            all(abs(x$full_price_value-x$gross_spend-x$discount)<1e-8))
  bin <- match(x$home_district,c(AREAS$id,":outside"))
  group <- ((xo-1)*D+x$day-1)*AREA_BINS+bin
  total <- function(v) {
    raw <- numeric(D*N_OUTLETS*AREA_BINS)
    if (any(visits)) {
      by_area <- rowsum(v[visits],group[visits],reorder=FALSE)
      raw[as.integer(rownames(by_area))] <- by_area[,1]
    }
    apply(array(raw,c(AREA_BINS,D,N_OUTLETS)),c(2,3),sum)
  }
  gross <- total(x$gross_spend)
  back <- matrix(0,D,N_OUTLETS)
  r <- which(refunds)
  if (length(r)) {
    batches <- rowsum(x$return_amount[r],paste(x$day[r],xo[r],x$return_batch[r]),reorder=FALSE)
    ij <- do.call(rbind,strsplit(rownames(batches)," ",fixed=TRUE))
    for (k in seq_len(nrow(ij))) {
      i <- as.integer(ij[k,1]); j <- as.integer(ij[k,2])
      back[i,j] <- back[i,j]+batches[k,1]
    }
  }
  metric("visits",total(x$visits),TRUE)
  metric("paid_visits",total(x$paid_visits),TRUE)
  metric("units",total(x$units),TRUE)
  metric("full_price_value",total(x$full_price_value))
  metric("gross_sales",gross)
  metric("delivery_charges",total(x$delivery_charges))
  metric("returns_units",matrix(tabulate((xo[r]-1L)*D+x$day[r],D*N_OUTLETS),D),TRUE)
  metric("returns_value",back)
  metric("net_sales",gross-back)
  metric("visits",apply(tally$visits,c(1,3),sum),TRUE)
  metric("paid_visits",apply(tally$visits[,,,1,drop=FALSE],c(1,3),sum),TRUE)
  metric("gross_sales",apply(tally$sales,c(1,3),sum))
  metric("returns_value",tally$refunds)
  metric("returns_units",tally$ret_units,TRUE)
  metric("cost_of_goods",apply(tally$cogs,c(1,3),sum)-tally$ret_back_cost-tally$ret_lost_cost)
  metric("returns_written_off_at_cost",tally$ret_lost_cost)
  for (f in c("staff_cost","logistics")) metric(f,cbind(tally[[f]],matrix(0,D,N_BRANDS)))
  online_costs <- c(online_fulfilment="fulfilment",online_shipping="shipping",delivery_charges="delivery")
  for (f in names(online_costs)) metric(f,cbind(matrix(0,D,N_STORES),tally[[online_costs[[f]]]]))
  # Every basket and refund must identify the actual sold unit(s), not just match the total.
  L <- ledger_view()
  pp <- which(paid)
  # Imported, still-open lines retain their original IDs in the series.
  ids_in_ledger <- c(ledger$old_ids,ledger$last_id+seq_len(ledger$n-ledger$prior))
  stopifnot(sum(x$units)==ledger$n-ledger$prior,all(x$last_line_id[pp]-x$first_line_id[pp]+1L==x$units[pp]),
            !anyDuplicated(x$first_line_id[r]),setequal(x$first_line_id[r],ids_in_ledger[L$returned]))
  if (length(pp)) {
    owner <- rep(pp,x$units[pp])
    lines <- match(x$first_line_id[owner]+sequence(as.integer(x$units[pp]))-1L,ids_in_ledger)
    stopifnot(!anyDuplicated(lines),setequal(lines,which(L$day>0L)),all(L$hh[lines]==x$household_id[owner]),
              all(L$day[lines]==x$day[owner]),all(L$outlet[lines]==xo[owner]),
              all(ledger$sale_visit[lines]==x$visit_id[owner]))
    test(x$event_id[pp],"basket",rowsum(L$paid[lines],owner,reorder=FALSE)[,1],x$gross_spend[pp])
  }
  if (length(r)) {
    l <- match(x$first_line_id[r],ids_in_ledger)
    tiers <- vapply(l,function(idx) TIER_IDS[[L$brand[idx]]][ledger$sale_tier[idx]],"")
    stopifnot(all(x$sale_day[r]==L$day[l]),all(x$sale_visit_id[r]==ledger$sale_visit[l]),
              all(x$loyalty_tier[r]==tiers),all(x$household_id[r]==L$hh[l]),
              all(x$day[r]==L$ret_day[l]),all(xo[r]==L$outlet[l]),all(x$return_amount[r]==L$paid[l]),
              all(x$return_store_id[r]==c(":post",STORES$id)[L$ret_store[l]+1L]))
  }
  # Rebuild all published columns, respecting the engine's outlet order and
  # independent rounding of each day x brand x channel cell.
  brand_sum <- function(f,channel="both") {
    v <- matrix(0,D,N_OUTLETS)
    v[idx] <- s[[f]]
    if (channel=="store") v[,OUTLET_ONLINE] <- 0
    if (channel=="online") v[,!OUTLET_ONLINE] <- 0
    v %*% (outer(OUTLET_BRAND,seq_len(N_BRANDS),"==")*1)
  }
  pub <- function(f,y,count=FALSE) test(ak,f,as.vector(t(y)),a[[f]],count,TRUE)
  pub("store_visits",brand_sum("visits","store"),TRUE)
  pub("online_visits",brand_sum("visits","online"),TRUE)
  pub("receipts",brand_sum("paid_visits","store"),TRUE)
  pub("online_orders",brand_sum("paid_visits","online"),TRUE)
  for (f in c("gross_sales","net_sales")) for (ch in c("store","online"))
    pub(paste0(ch,"_",f),brand_sum(f,ch))
  for (f in c("gross_sales","returns_units","returns_value","net_sales","full_price_value","units",
              "cost_of_goods","returns_written_off_at_cost","staff_cost","logistics","online_fulfilment",
              "online_shipping","delivery_charges"))
    pub(f,brand_sum(f),f %in% c("units","returns_units"))
  spend <- matrix(0,D,N_BRANDS)
  for (k in seq_len(N_CHANNELS)) {
    name <- CHANNEL_IDS[k]
    pub(paste0("spend_",name),tally$spend[,,k])
    stopifnot(all(a[[paste0("pressure_",name)]]==round(as.vector(t(tally$pressure[,,k])),4)))
    spend <- spend+tally$spend[,,k]
  }
  pub("marketing",spend)
  offers <- matrix(0,D,N_BRANDS)
  for (k in seq_len(nrow(OFFERS))) {
    i <- OFFERS$from[k]; b <- OFFERS$brand[k]
    if (i<=0L) next
    offers[i,b] <- offers[i,b]+sum(ofr$sent[[k]])*OFFERS$send_cost[k]
  }
  pub("offers",offers)
  pub("return_postage",sweep(tally$post_parcels,2,RETURNS$post_cost,"*"))
  cat("Reconciled",nrow(x),"customer events,",nrow(s),"outlet days,",nrow(a),"brand days\n")
}
