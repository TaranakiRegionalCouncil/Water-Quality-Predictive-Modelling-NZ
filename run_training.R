# In RStudio open the .Rproj, source this file, then call run_training().
# From a terminal use Rscript --vanilla run_training.R [setup|check|quick|full] [input-file].
run_training <- function(mode = "full", project_dir = getwd(), input_file = NULL) {
  if (length(mode) != 1L || !mode %in% c("setup", "check", "quick", "full")) {
    stop("Choose one mode: setup, check, quick, or full.", call. = FALSE)
  }
  root <- normalizePath(project_dir, winslash = "/", mustWork = TRUE)
  helpers <- file.path(root, "R-helper")
  if (!file.exists(file.path(helpers, "prepare_data.R"))) {
    stop("Open bacterial-training.Rproj in the project folder and try again.", call. = FALSE)
  }
  source(file.path(helpers, "environment.R"), local = TRUE)
  source(file.path(helpers, "prepare_data.R"), local = TRUE)
  source(file.path(helpers, "train.R"), local = TRUE)
  input <- if (is.null(input_file)) file.path(root, "metadata", "2_bacterial_data_with_rain.rds") else input_file
  if (!file.exists(input)) stop("Input file not found: ", input, call. = FALSE)
  data <- switch(tolower(tools::file_ext(input)),
                 csv = read_input_csv(input), rds = read_base(input),
                 stop("Choose a .csv or .rds input file.", call. = FALSE))
  message(sprintf("Input ready: %s samples across %d sites (%s training, %s held out).",
                  format(nrow(data), big.mark = ","), length(unique(data$site_code)),
                  format(sum(data$training_index), big.mark = ","),
                  format(sum(!data$training_index), big.mark = ",")))
  backend_env <- load_environment(install = mode == "setup")
  if (mode %in% c("setup", "check")) return(invisible(TRUE))

  config <- list(mode = mode, preparation_seed = 1000L, network_seed = 31014L,
                 weight_rounds = 40L, epochs = 20L)
  if (mode == "quick") {
    config$weight_rounds <- 2L
    config$epochs <- 1L
  }
  parent <- file.path(root, "output")
  if (!dir.exists(parent) && !dir.create(parent)) stop("Could not create output folder: ", parent)
  # A unique folder prevents reruns and simultaneous runs from overwriting a model.
  out <- tempfile(paste0(mode, "-", format(Sys.time(), "%Y%m%d-%H%M%S"), "-"), tmpdir = parent)
  partial <- paste0(out, ".partial")
  if (!dir.create(partial)) stop("Could not start a new output folder in ", parent)
  started <- Sys.time()
  message("Preparing observed and synthetic training rows. Working folder: ", partial)
  capture.output(prepared <- prepare_data(data, config$preparation_seed), file = file.path(partial, "synthesis.log"))
  rows <- prepared$rows
  message(sprintf("Prepared %d training rows, including %d synthetic rows. Held out %d observed rows.",
                  sum(rows$training_index), sum(rows$synthetic), sum(!rows$training_index)))
  saveRDS(rows, file.path(partial, "processed_rows.rds"))
  saveRDS(prepared$preprocessing, file.path(partial, "preprocessing.rds"))
  backend <- new.env(parent = environment())
  reticulate::source_python(file.path(helpers, "network.py"), envir = backend)
  train_models(prepared, backend, config, partial)
  capture.output({
    print(config)
    cat("\nInput MD5:", unname(tools::md5sum(input)),
        "\nElapsed minutes:", round(as.numeric(difftime(Sys.time(), started, units = "mins")), 2), "\n")
    cat("R:", as.character(getRversion()), "\nPython:", as.character(reticulate::py_config()$version), "\n")
    cat("TensorFlow", backend_env$`__version__`, " / Keras", reticulate::import("keras")$`__version__`, "\n")
    for (pkg in c("NADA", "synthpop", "reticulate")) {
      cat(pkg, as.character(packageVersion(pkg)), "\n")
    }
  }, file = file.path(partial, "run_info.txt"))
  if (!file.rename(partial, out)) stop("Training finished. Results are in ", partial)
  message("Finished. Open performance.csv in:\n", out)
  invisible(out)
}

if (sys.nframe() == 0L) {
  args <- commandArgs(trailingOnly = TRUE)
  script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1])
  if (length(args) > 2L) stop("Usage: Rscript run_training.R [mode] [input-file]")
  run_training(if (length(args)) args[1] else "full", dirname(normalizePath(script)),
               input_file = if (length(args) == 2L) args[2])
}
