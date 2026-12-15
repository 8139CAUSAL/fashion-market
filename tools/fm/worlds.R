fm_write <- function(text, path) {
  writeBin(charToRaw(enc2utf8(as.character(text))), path)
}

fm_table <- function(x, path="") {
  write.table(x, file=path, sep=",", row.names=FALSE, col.names=TRUE,
              na="", qmethod="double", fileEncoding="UTF-8")
}

fm_validate <- function(problems, notes=character()) {
  for (note in notes) message(note)
  if (length(problems)) {
    errors <- vapply(problems, function(p) paste0(p$path, ": ", p$message), "")
    fm_abort(2L, paste(errors, collapse="\n"))
  }
}

fm_parse <- function(path) {
  if (!file.exists(path)) stop("Missing input file ", path)
  # Always pass JSON text, never a URL or a second file path, to jsonlite.
  text <- paste0("\n", read_text(path))
  tryCatch(world_parse(text), error=function(e) fm_abort(2L, conditionMessage(e)))
}

fm_world <- function(a, patch=NULL) {
  base <- fm_parse(a$files[1])
  W <- tryCatch(world_resolve(world_upgrade(base), file.path(a$repo, "layouts")),
                error=function(e) fm_abort(2L, conditionMessage(e)))
  W <- world_defaults(W)
  notes <- UPGRADE_NOTES
  if (!is.null(patch)) {
    env <- list2env(list(W=W), parent=globalenv())
    sys.source(normalizePath(patch, mustWork=TRUE), envir=env)
    W <- env$W
  }
  if (!is.null(a$seed) && is.list(W)) W$seed <- a$seed
  if (is.list(W) && !"ad_mode" %in% names(W) && !is.null(a$parent_mode)) W$ad_mode <- a$parent_mode
  if (!is.null(a[["ad-mode"]]) && is.list(W)) W$ad_mode <- a[["ad-mode"]]
  fm_validate(world_check(W), notes)
  text <- world_text(W)
  # Run the exact representation that another process can replay.
  W <- world_parse(text)
  fm_validate(world_check(W))
  list(world=W, text=text, notes=notes)
}

fm_diff <- function(left, right) {
  changes <- list()
  visit <- function(x,y,path,missing_x=FALSE,missing_y=FALSE) {
    if (!missing_x && !missing_y) {
      if (identical(x,y)) return()
      if (is.list(x) && is.list(y) && is.null(names(x)) == is.null(names(y))) {
        if (is.null(names(x))) {
          for (k in seq_len(max(length(x),length(y))))
            visit(if (k<=length(x)) x[[k]], if (k<=length(y)) y[[k]],
                  item_path(path,k), k>length(x), k>length(y))
        } else {
          for (k in union(names(x), names(y)))
            visit(x[[k]],y[[k]],join_path(path,k),!k %in% names(x),!k %in% names(y))
        }
        return()
      }
      if (identical(world_text(x), world_text(y))) return()
    }
    changes[[length(changes)+1L]] <<- data.frame(path=path,
      before=if (missing_x) "<missing>" else trimws(world_text(x)),
      after=if (missing_y) "<missing>" else trimws(world_text(y)))
  }
  visit(left,right,"")
  if (length(changes)) do.call(rbind,changes) else data.frame(path=character(),before=character(),after=character())
}

fm_dispatch <- function(a) {
  f <- a$files
  switch(a$cmd,
    schema=cat(to_json(world_schema()), "\n", sep=""),
    check={
      if (!file.exists(f[1])) stop("Missing input file ", f[1])
      result <- world_check_file(f[1], file.path(a$repo,"layouts"))
      fm_validate(result$problems, result$notes)
      message("OK ", f[1])
    },
    build={
      w <- fm_world(a, f[2])
      if (file.exists(a$out) && normalizePath(a$out) %in% normalizePath(f))
        fm_usage("Output would overwrite an input")
      dir.create(dirname(a$out), recursive=TRUE, showWarnings=FALSE)
      fm_write(w$text, a$out)
    },
    diff=fm_table(fm_diff(fm_parse(f[1]),fm_parse(f[2]))),
    events=fm_table(fm_events(fm_world(a)$world)),
    calendar=fm_table(fm_calendar(fm_world(a)$world)),
    run=fm_run(a),
    compare=return(fm_compare(f[1],f[2])),
    batch=fm_batch(a),
    stitch=fm_stitch(a))
  0L
}
