# Parse dates and keys, but never reformat the original CSV fields. Quoted
# calendar names can span lines. Escaped quotes occur in pairs.
fm_slice <- function(path, m, run, start, offset) {
  lines <- readLines(path, warn=FALSE, encoding="UTF-8")
  rows <- read.csv(text=lines, check.names=FALSE, colClasses="character", na.strings=NULL)
  if (!nrow(rows) && basename(path)=="calendar.csv" && length(lines)==1L &&
      identical(head(names(rows),3L),c("day","week","weekday")))
    return(list(header=paste0("run,date,t,",lines[1L]),body=character()))
  body <- lines[-1L]
  quoted <- cumsum(nchar(gsub('[^"]', "", body))) %% 2L
  starts <- which(c(0L,head(quoted,-1L))==0L)
  if (!nrow(rows) || length(starts)!=nrow(rows) || tail(quoted,1L)!=0L ||
      !identical(head(names(rows),3L),c("day","week","weekday")))
    stop("Invalid CSV in ",path)
  day <- as.integer(rows$day)
  t <- offset + day
  date <- start + t - 1L
  if (anyNA(day) || any(day < 1L | day > m$season_days) ||
      any(rows$day!=as.character(day)) || any(rows$week!=week_of(day)) ||
      any(rows$weekday!=DAYS[(as.integer(date)+3L) %% 7L + 1L]))
    stop("Invalid day, week or weekday in ",path)
  if (basename(path)=="export.csv") {
    brands <- trimws(vapply(m$brands,function(b) b$name,""))
    if (!identical(day,rep(seq_len(m$season_days),each=length(brands))) ||
        !identical(rows$brand,rep(brands,m$season_days)))
      stop("Incomplete or unordered brand days in ",path)
  }
  body[starts] <- paste(run,format(date,"%Y-%m-%d"),t,body[starts],sep=",")
  list(header=paste0("run,date,t,",lines[1L]),body=body)
}

fm_stitch <- function(a) {
  plan <- fm_plan(a$files[1])
  if (!fm_string(plan$start) || !grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$",plan$start) ||
      !all(vapply(plan$runs,fm_string,TRUE))) fm_usage("Expected start date and run directories")
  start <- as.Date(plan$start,format="%Y-%m-%d")
  if (is.na(start) || (as.integer(start)+3L) %% 7L != 0L) fm_usage("Start must be a Monday")
  inputs <- lapply(plan$runs,function(dir) {
    m <- fm_manifest(dir)
    if (!identical(m$type,"run") || !fm_verify(dir,m) || !fm_string(m$source$sha256))
      stop("Incomplete or changed run at ",dir)
    m
  })
  signature <- function(m) list(m$source$sha256,m$source$commit,m$ad_mode,m$brands,
                                m$identity$R,m$identity$NetLogoR)
  if (!all(vapply(inputs,function(m) identical(signature(m),signature(inputs[[1L]])),TRUE)))
    stop("Runs differ in source, runtime, ad mode or ordered brands")
  linked <- any(vapply(inputs,function(m) !is.null(m$parent_state_sha256), TRUE))
  if (linked) {
    for (i in seq_along(inputs)[-1L]) {
      prior <- inputs[[i-1L]]
      child <- inputs[[i]]
      if (!identical(prior$checkpoint_sha256,child$parent_state_sha256) ||
          !identical(prior$elapsed_days,child$series_offset) || prior$seed!=child$seed)
        stop("Broken checkpoint chain before run ",i)
    }
  } else if (length(inputs)>1L) message("Stitching independent fresh runs. No state was passed.")
  days <- vapply(inputs,function(m) m$season_days,0)
  if (any(head(days,-1L) %% 7L != 0L)) fm_usage("Only the final run may have a partial week")
  offsets <- c(0,head(cumsum(days),-1L))
  files <- c("export.csv","calendar.csv")
  fm_publish(a$out,function(dir) {
    for (f in files) {
      dest <- file.path(dir,f)
      for (i in seq_along(inputs)) {
        path <- file.path(plan$runs[[i]],f)
        slice <- fm_slice(path,inputs[[i]],i,start,offsets[i])
        if (i==1L) {
          header <- slice$header
          writeLines(header,dest)
        } else if (!identical(header,slice$header)) stop("Different columns in ",path)
        if (length(slice$body)) cat(slice$body,file=dest,append=TRUE,sep="\n")
      }
    }
    fm_finish(dir,list(type="stitch",series_mode=if (linked) "continuation" else "independent",plan=plan,inputs=inputs),files)
  })
}
