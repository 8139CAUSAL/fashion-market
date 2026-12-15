fm_plan <- function(path) {
  plan <- tryCatch(jsonlite::read_json(path,simplifyVector=FALSE),
                   error=function(e) fm_usage("Cannot read plan: ",conditionMessage(e)))
  if (!is.list(plan) || !is.list(plan$runs) || !length(plan$runs) || !is.null(names(plan$runs)))
    fm_usage("Expected a nonempty runs array")
  plan
}

fm_string <- function(x) is.character(x) && length(x)==1L && nzchar(trimws(x))

fm_batch <- function(a) {
  runs <- fm_plan(a$files[1])$runs
  switches <- c("stores","customers","exposures")
  allowed <- c("world","out","seed","ad_mode","resume",switches)
  commands <- lapply(seq_along(runs),function(i) {
    r <- runs[[i]]
    invalid <- function() fm_usage("Invalid batch run ",i)
    if (!is.list(r) || anyDuplicated(names(r)) || length(setdiff(names(r),allowed)) ||
        !fm_string(r$world) || !fm_string(r$out) || startsWith(r$world,"-")) invalid()
    args <- c(a$script,"run",r$world,"--repo",a$repo,"--out",r$out)
    if ("resume" %in% names(r)) {
      if (!fm_string(r$resume)) invalid()
      args <- c(args,"--resume",r$resume)
    }
    if ("seed" %in% names(r)) {
      if (!is.numeric(r$seed) || length(r$seed)!=1 || r$seed!=floor(r$seed)) invalid()
      args <- c(args,"--seed",as.character(r$seed))
    }
    if ("ad_mode" %in% names(r)) {
      if (!fm_string(r$ad_mode) || !r$ad_mode %in% c("pressure","discrete")) invalid()
      args <- c(args,"--ad-mode",r$ad_mode)
    }
    for (flag in intersect(names(r),switches)) {
      if (!is.logical(r[[flag]]) || length(r[[flag]])!=1L) invalid()
      if (r[[flag]]) args <- c(args,paste0("--",flag))
    }
    if (isTRUE(a$force)) args <- c(args,"--force")
    args
  })
  # Resolve the longest existing prefix so relative aliases cannot race.
  canonical <- function(path) {
    path <- path.expand(path)
    if (file.exists(path)) return(normalizePath(path))
    parent <- canonical(dirname(path))
    switch(basename(path),"."=parent,".."=dirname(parent),file.path(parent,basename(path)))
  }
  dest <- vapply(runs,function(r) canonical(r$out),"")
  if (anyDuplicated(dest) || any(vapply(dest,function(d) any(startsWith(dest,paste0(d,"/"))),TRUE)))
    fm_usage("Run directories must be distinct and non-overlapping")

  # A clean R process for every run, including when jobs is one. A worker
  # finishes a complete output directory or exits without publishing it.
  invoke <- function(args) system2(file.path(R.home("bin"),"Rscript"),c("--vanilla",shQuote(args)))
  # Resolve the dependency graph before publishing any output. Both a run
  # directory and its checkpoint file can name a parent, in any plan order.
  parent <- vapply(runs,function(r) {
    if (is.null(r$resume)) return(0L)
    path <- canonical(r$resume)
    if (basename(path)=="checkpoint.fmstate") path <- dirname(path)
    match(path,dest,nomatch=0L)
  },0L)
  levels <- list()
  pending <- seq_along(runs)
  while (length(pending)) {
    ready <- pending[!parent[pending] %in% pending]
    if (!length(ready)) fm_usage("Cycle in batch checkpoint dependencies")
    levels[[length(levels)+1L]] <- ready
    pending <- setdiff(pending,ready)
  }
  for (ready in levels) {
    result <- parallel::mclapply(commands[ready],invoke,mc.cores=min(a$jobs,length(ready)),
                                 mc.preschedule=FALSE,mc.set.seed=FALSE)
    bad <- ready[!vapply(result,identical,TRUE,0L)]
    if (length(bad)) {
      refused <- any(vapply(result,identical,TRUE,2L))
      fm_abort(if (refused) 2L else 1L,"Unfinished batch runs: ",paste(bad,collapse=", "))
    }
  }
}
