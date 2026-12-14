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

# Only a single day's contacts and the season's paid visit keys need to be
# in memory. Labels look forward, never feed back into today's decisions.
fm_paths <- function(dir) {
  spool <- file.path(dir,sprintf(".touch-%03d.rds",seq_len(SEASON_DAYS)))
  purchases <- vector("list", SEASON_DAYS)
  key <- function(h,b,i) ((as.double(h)-1)*N_BRANDS+b-1)*SEASON_DAYS+i
  record <- function(closed) {
    i <- closed$day
    saveRDS(fm_touches(closed),spool[i],compress=FALSE)
    v <- closed$d
    p <- which(!v$ret & v$outcome==1L)
    p <- p[order(v$outcome_at[p],p)]
    purchases[[i]] <<- data.frame(key=key(v$hh[p],v$brand[p],i),day=rep.int(i,length(p)),visit=p)
  }
  finish <- function() {
    p <- do.call(rbind,purchases)
    # All morning contacts precede all paid visits. The first checkout of
    # the day closes its path, even if the household buys again that day.
    p <- p[!duplicated(p$key),,drop=FALSE]
    p <- p[order(p$key),,drop=FALSE]
    for (i in seq_along(spool)) {
      x <- readRDS(spool[i])
      unlink(spool[i])
      idx <- findInterval(key(x$h,x$b,i)-1,p$key)+1L
      target <- p$key[idx]
      valid <- !is.na(target) & target<=key(x$h,x$b,SEASON_DAYS)
      idx[!valid] <- NA_integer_
      next_day <- p$day[idx]
      brand <- BRANDS$id[x$b]
      rows <- data.frame(household_id=x$h,day=rep.int(i,nrow(x)),
        brand_id=brand,brand=BRANDS$name[x$b],
        channel=c("email_offer",CHANNEL_IDS)[x$k+1L],
        offer_id=c(NA_character_,OFFERS$id)[x$offer+1L],
        offer_name=c(NA_character_,OFFERS$name)[x$offer+1L],
        phase=ifelse(x$offer>0L,"offer","paid"),sequence=x$seq,
        journey_id=if (nrow(x)) paste(x$h,brand,ifelse(valid,next_day,"end"),sep=":") else character(),
        conversion=as.integer(valid),conversion_day=next_day,conversion_visit_id=p$visit[idx])
      fm_append(rows,file.path(dir,"exposures.csv"))
    }
  }
  list(record=record,finish=finish)
}
