# Keep installed software outside the repository so the project stays portable.
training_library <- function() {
  version <- paste(R.version$major, strsplit(R.version$minor, ".", fixed = TRUE)[[1]][1], sep = ".")
  file.path(tools::R_user_dir("fibtraining", "data"), R.version$platform, version)
}

training_packages <- c(NADA = "1.6-1.1", synthpop = "1.8.0", reticulate = "1.41.0")

load_environment <- function(install = FALSE) {
  path <- training_library()
  if (install && !dir.exists(path) && !dir.create(path, recursive = TRUE)) {
    stop("Could not create the R package folder: ", path, call. = FALSE)
  }
  .libPaths(c(path, .libPaths()))
  needed <- names(training_packages)[!vapply(names(training_packages), function(pkg) {
    length(find.package(pkg, quiet = TRUE)) > 0L && packageVersion(pkg) >= training_packages[[pkg]]
  }, logical(1))]
  if (length(needed) && install) {
    install.packages(needed, lib = path, repos = "https://cloud.r-project.org")
  }
  for (pkg in names(training_packages)) {
    if (!requireNamespace(pkg, quietly = TRUE) || packageVersion(pkg) < training_packages[[pkg]]) {
      stop("Missing or outdated R package '", pkg, "'. Run setup in a fresh R session.", call. = FALSE)
    }
  }

  # The managed environment provides a matching Python even when other versions are installed.
  Sys.setenv(RETICULATE_PYTHON = "managed", TF_CPP_MIN_LOG_LEVEL = "2",
             CUDA_VISIBLE_DEVICES = "-1", TF_NUM_INTRAOP_THREADS = "1", TF_NUM_INTEROP_THREADS = "1")
  if (!install) Sys.setenv(UV_OFFLINE = "1")
  if (install) Sys.unsetenv("UV_OFFLINE")
  reticulate::py_require(c("numpy==1.26.4", "tensorflow==2.14.0", "keras==2.14.0"),
                         python_version = "3.11", action = "set")
  tf <- tryCatch(reticulate::import("tensorflow"), error = function(e) {
    stop("Could not load the training backend. Run setup in a fresh R session.\n",
         conditionMessage(e), call. = FALSE)
  })
  if (tf$`__version__` != "2.14.0") stop("Restart R to activate the training environment.")
  message("Ready: ", R.version.string, ", Python ", reticulate::py_config()$version_string,
          ", TensorFlow ", tf$`__version__`, ".")
  invisible(tf)
}
