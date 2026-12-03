# Run source("prepare_council_data.R") from the project folder in RStudio.
prepare_council_data <- function(csv_path, rds_path = "council_data.rds") {
  if (file.exists(rds_path)) stop("Choose a new RDS filename. This file already exists: ", rds_path)
  helpers <- new.env(parent = globalenv())
  sys.source(file.path("R-helper", "prepare_data.R"), envir = helpers)
  data <- helpers$read_input_csv(csv_path)
  print(with(data, table(site_code, training_index,
                         dnn = c("Site", "Training flag"))))
  saveRDS(data, rds_path)
  message("Saved checked council input to ", rds_path)
  invisible(data)
}
