fm_sha <- function(path) digest::digest(file=path, algo="sha256")
fm_hash <- function(text) digest::digest(enc2utf8(text), algo="sha256", serialize=FALSE)

fm_source <- function(a) {
  cli <- dirname(a$script)
  model <- list.files(file.path(a$repo,"model"), pattern="[.](R|json)$")
  layouts <- list.files(file.path(a$repo,"layouts"), pattern="[.]json$")
  files <- c(file.path(a$repo,"model",model), file.path(a$repo,"layouts",layouts),
             a$script, list.files(file.path(cli,"fm"),pattern="[.]R$",full.names=TRUE))
  launcher <- file.path(dirname(cli),"bin","fm")
  if (file.exists(launcher)) files <- c(files,launcher)
  sha <- fm_hash(paste(vapply(sort(files,method="radix"),fm_sha,""),collapse="\n"))
  commit <- clean <- NULL
  if (file.exists(file.path(a$repo,".git")) && nzchar(Sys.which("git"))) {
    git <- function(args) {
      result <- suppressWarnings(system2("git",c("-C",shQuote(a$repo),args),stdout=TRUE,stderr=FALSE))
      if (is.null(attr(result,"status"))) result
    }
    commit <- git(c("rev-parse","HEAD"))
    status <- git(c("status","--porcelain"))
    if (!is.null(status)) clean <- !length(status)
  }
  list(sha256=sha,commit=commit,clean=clean)
}

fm_manifest <- function(dir) {
  jsonlite::read_json(file.path(dir,"manifest.json"),simplifyVector=FALSE)
}

fm_files <- function(flags) {
  c("world.json","export.csv","calendar.csv","checkpoint.fmstate",if (isTRUE(flags$stores)) "stores.csv",
    if (isTRUE(flags$customers)) "transactions.csv",if (isTRUE(flags$exposures)) "exposures.csv")
}

fm_verify <- function(dir, m) {
  run <- identical(m$type,"run")
  files <- if (run) fm_files(m$flags) else c("export.csv","calendar.csv")
  if (!isTRUE(m$complete) || anyDuplicated(names(m$sha256)) || !setequal(names(m$sha256),files)) return(FALSE)
  intact <- all(vapply(files, function(f) {
    path <- file.path(dir,f)
    file.exists(path) && identical(m$sha256[[f]],fm_sha(path))
  }, TRUE))
  if (!intact || !run) return(intact)
  w <- fm_parse(file.path(dir,"world.json"))
  identical(m$checkpoint_sha256,m$sha256[["checkpoint.fmstate"]]) &&
    identical(m$parent_state_sha256,m$identity$parent_state_sha256) &&
    identical(m$series_offset,m$identity$series_offset) &&
    isTRUE(m$elapsed_days == m$series_offset + m$season_days) &&
    isTRUE((m$series_offset==0L) == is.null(m$parent_state_sha256)) &&
    identical(m$identity$world_sha256,m$sha256[["world.json"]]) &&
    identical(m$identity$source,m$source$sha256) && identical(m$identity$commit,m$source$commit) &&
    identical(m$identity$flags,m$flags) && identical(m$seed,w$seed) &&
    identical(m$brands,lapply(w$brands,function(b) b[c("id","name")])) &&
    identical(m$ad_mode,w$ad_mode %||% "pressure") && identical(m$season_days,w$season_days) &&
    identical(m$households,w$macro$households)
}

fm_finish <- function(dir,m,files) {
  m$sha256 <- setNames(lapply(file.path(dir,files),fm_sha),files)
  m$complete <- TRUE
  jsonlite::write_json(m,file.path(dir,"manifest.json"),pretty=TRUE,auto_unbox=TRUE,
                       null="null",digits=NA)
  if (!fm_verify(dir,fm_manifest(dir))) stop("Output verification failed")
}

# Publish only finished directories. Never remove files outside the known run set.
fm_publish <- function(out, build, replace=FALSE) {
  out <- sub("/+$","",path.expand(out))
  if (!nzchar(out) || basename(out) %in% c(".","..")) fm_usage("Choose a new output directory")
  parent <- dirname(out)
  dir.create(parent, showWarnings=FALSE, recursive=TRUE)
  stage <- tempfile(paste0(".",basename(out),".partial-"),tmpdir=parent)
  if (!dir.create(stage)) stop("Cannot stage output beside ",out)
  on.exit(unlink(stage, recursive=TRUE), add=TRUE)
  build(stage)
  backup <- NULL
  if (file.exists(out)) {
    contents <- list.files(out,all.files=TRUE,no..=TRUE)
    allowed <- c("manifest.json",fm_files(list(stores=TRUE,customers=TRUE,exposures=TRUE)))
    if (!dir.exists(out) || nzchar(Sys.readlink(out)) ||
        (length(contents) && (!replace || !"manifest.json" %in% contents ||
                              !all(contents %in% allowed) || any(dir.exists(file.path(out,contents))))))
      stop("Refusing to replace unrelated files at ",out)
    backup <- tempfile(".fm-previous-",tmpdir=parent)
    if (!file.rename(out,backup)) stop("Cannot move existing output")
  }
  if (!file.rename(stage,out)) {
    if (!is.null(backup)) file.rename(backup,out)
    stop("Cannot publish ",out)
  }
  if (!is.null(backup)) unlink(backup,recursive=TRUE)
  message("Finished ",out)
}
