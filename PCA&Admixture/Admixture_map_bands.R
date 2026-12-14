############################################################
# Admixture_map_bands.R
# TESS3-style map: each pixel takes the colour of its dominant cluster, and
# the SHADE (light -> dark, in discrete bands) shows how strongly that
# cluster dominates. Uses your ADMIXTURE Q matrix, kriged over the range.
# Written without access to your files, so not run end-to-end.
############################################################

library(sf); library(terra); library(fields); library(ggplot2)
library(ggspatial); library(rnaturalearth); library(rnaturalearthdata)

# ---- 1. Read ADMIXTURE Q (first column = sample name) ---------------------
q_file <- "admixture_K5_named.Q"          # <-- your file with names
Q <- as.matrix(read.table(q_file, header = FALSE, sep = "", row.names = 1))
colnames(Q) <- paste0("X", seq_len(ncol(Q)))
Q <- Q / rowSums(Q)
K <- ncol(Q)

# ---- 2. Match coordinates by sample name ----------------------------------
cf <- read.table("coords_withname.coords", header = FALSE, sep = ";",
                 col.names = c("Ind", "lat", "long"), stringsAsFactors = FALSE)
cf$Ind <- trimws(cf$Ind)
if (length(setdiff(rownames(Q), cf$Ind)) || length(setdiff(cf$Ind, rownames(Q)))) {
  print(setdiff(rownames(Q), cf$Ind)); print(setdiff(cf$Ind, rownames(Q)))
  stop("Sample names differ between the Q file and the coords file.")
}
cf <- cf[match(rownames(Q), cf$Ind), ]
stopifnot(identical(cf$Ind, rownames(Q)))
long_lat <- as.matrix(cf[, c("long", "lat")])

# ---- 3. Settings ----------------------------------------------------------
# One base colour per cluster; each becomes a light -> dark ramp.
# (Like the red / blue / green in the example. Edit to taste.)
cluster_colors <- c(X1 = "#66A61D", X2 = "#7570B3", X3 = "#E6AC2F",
                    X4 = "#E93F33", X5 = "#E7298A")
n_levels <- 9           # number of shade bands per cluster (fewer = coarser bands)
n_rows   <- 500         # raster resolution (rows); higher = finer but slower

# ---- 4. Kriging range (theta, degrees) by leave-one-out -------------------
loo_rmse <- function(theta) {
  err <- sapply(seq_len(nrow(Q)), function(i)
    sapply(seq_len(K), function(k) {
      fit <- fields::Krig(long_lat[-i, ], Q[-i, k], theta = theta)
      as.numeric(predict(fit, long_lat[i, , drop = FALSE])) - Q[i, k]
    }))
  sqrt(mean(err^2))
}
thetas <- c(0.5, 1, 2, 3, 5, 10, 20)
cv <- sapply(thetas, loo_rmse)
print(data.frame(theta = thetas, LOO_RMSE = cv))
best_theta <- thetas[which.min(cv)]
# best_theta <- 2        # <-- or set by hand (bigger = smoother, longer reach)
cat("Using theta =", best_theta, "\n")

# ---- 5. Grid over the species range ---------------------------------------
range_ll <- st_transform(st_read("./smoothed_speluncaeonly_dist.shp", quiet = TRUE), 4326)
e <- terra::ext(terra::vect(range_ll))
asp <- (e$xmax - e$xmin) / (e$ymax - e$ymin)
tmpl <- terra::rast(e, nrows = n_rows, ncols = round(n_rows * asp), crs = "EPSG:4326")
inside <- terra::rasterize(terra::vect(range_ll), tmpl, field = 1)
ok <- which(!is.na(terra::values(inside)[, 1]))
xy <- terra::xyFromCell(tmpl, ok)

# ---- 6. Krige each cluster, then clamp and renormalise --------------------
chunks <- split(seq_len(nrow(xy)), ceiling(seq_len(nrow(xy)) / 50000))
pred <- sapply(seq_len(K), function(k) {
  fit <- fields::Krig(long_lat, Q[, k], theta = best_theta)
  out <- numeric(nrow(xy))
  for (ii in chunks) out[ii] <- as.numeric(predict(fit, xy[ii, , drop = FALSE]))
  out
})
pred[pred < 0] <- 0
pred <- pred / pmax(rowSums(pred), 1e-9)

# ---- 7. Dominant cluster + shade band -------------------------------------
kmax <- max.col(pred, ties.method = "first")
vmax <- pred[cbind(seq_len(nrow(pred)), kmax)]
# bands run from 1/K (no cluster dominates) to 1 (pure)
lev <- findInterval(vmax, seq(1 / K, 1, length.out = n_levels + 1), all.inside = TRUE)

make_ramp <- function(col, n) {
  light <- colorRampPalette(c(col, "white"))(10)[8]    # pale end
  dark  <- colorRampPalette(c(col, "black"))(10)[5]    # deep end
  colorRampPalette(c(light, col, dark))(n)
}
pal_mat <- sapply(cluster_colors[colnames(Q)], make_ramp, n = n_levels)  # n_levels x K
fill <- pal_mat[cbind(lev, kmax)]
grid_df <- data.frame(x = xy[, 1], y = xy[, 2], fill = fill)

# ---- 8. Map: projected basemap layout, no axes -----------------------------
pad_frac  <- 0.25     # margin around the range, as a fraction of its width/height
panel_tag <- "(a)"    # set to NULL to drop the panel label
# line weights (ggplot linewidth units): raise for heavier lines
lw_countries <- 0.6
lw_coast     <- 0.5
lw_states    <- 0.35
lw_lakes     <- 0.25

# 8a. turn the coloured grid into an RGBA raster and project it (nearest
#     neighbour, so the shade bands keep crisp edges)
lamproj <- "+proj=laea +lat_0=-15 +lon_0=-55 +datum=WGS84 +units=m +no_defs"
rgbv <- t(col2rgb(fill))                                  # n x 3
vals <- matrix(NA_real_, nrow = terra::ncell(tmpl), ncol = 4)
vals[ok, ] <- cbind(rgbv, 255)
rgba <- terra::rast(tmpl, nlyrs = 4)
terra::values(rgba) <- vals
names(rgba) <- c("red", "green", "blue", "alpha")
genoscape_projected <- terra::project(rgba, lamproj, method = "near")

# 8b. basemap layers (reused if already in your session)
if (!exists("coastlines")) coastlines <- rnaturalearth::ne_download(scale = 10, type = "coastline", category = "physical", returnclass = "sf")
if (!exists("countries"))  countries  <- rnaturalearth::ne_download(scale = 10, type = "admin_0_boundary_lines_land", category = "cultural", returnclass = "sf")
if (!exists("states"))     states     <- rnaturalearth::ne_download(scale = 10, type = "admin_1_states_provinces_lines", category = "cultural", returnclass = "sf")
if (!exists("lakes"))      lakes      <- rnaturalearth::ne_download(scale = 10, type = "lakes", category = "physical", returnclass = "sf")

# 8c. crop window around the range (projected units)
range_proj <- st_transform(range_ll, st_crs(lamproj))
bb <- st_bbox(range_proj)
xr <- bb$xmax - bb$xmin; yr <- bb$ymax - bb$ymin
coord_limits <- list(xlim = c(bb$xmin - pad_frac * xr, bb$xmax + pad_frac * xr),
                     ylim = c(bb$ymin - pad_frac * yr, bb$ymax + pad_frac * yr))
site_coords_sf <- st_as_sf(cf, coords = c("long", "lat"), crs = 4326)

# 8d. draw
p <- ggplot() +
  ggspatial::layer_spatial(genoscape_projected) +
  geom_sf(data = lakes,      fill = "lightblue", colour = "gray30", linewidth = lw_lakes) +
  geom_sf(data = states,     fill = NA, colour = "black", linewidth = lw_states) +
  geom_sf(data = countries,  fill = NA, colour = "black", linewidth = lw_countries) +
  geom_sf(data = coastlines, fill = NA, colour = "black", linewidth = lw_coast) +
  geom_sf(data = site_coords_sf, fill = "darkgray", shape = 21,
          color = "lightgray", size = 1, stroke = 0.1) +
  theme_void() +
  labs(tag = panel_tag) +
  theme(plot.tag = element_text(face = "bold")) +
  coord_sf(crs = st_crs(lamproj), xlim = coord_limits$xlim,
           ylim = coord_limits$ylim, expand = FALSE)

ggsave("SpeluncaeOnly_AdmixMap_bands.pdf", p, width = 7, height = 6)
p

# ---- 9. Legend strip (shade bands for each cluster) -----------------------
leg <- expand.grid(level = seq_len(n_levels), cluster = colnames(Q))
leg$fill <- pal_mat[cbind(leg$level, match(leg$cluster, colnames(Q)))]
pl <- ggplot(leg, aes(level, cluster, fill = fill)) + geom_tile() +
  scale_fill_identity() + theme_minimal() +
  labs(x = "Ancestry coefficient (light = mixed, dark = pure)", y = NULL)
ggsave("SpeluncaeOnly_AdmixMap_bands_legend.pdf", pl, width = 5, height = 2)
