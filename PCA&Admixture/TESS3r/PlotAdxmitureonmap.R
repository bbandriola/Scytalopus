############################################################
# Admixture_map.R
# Map an ADMIXTURE Q matrix (K = 5) with smooth ancestry gradients.
# Uses the objects/functions already in your session:
#   cf (coords_withname.coords: Ind, lat, long), range polygon,
#   tess3Q_map_rasters, CreatePalette, FieldsKrigModel, as.qmatrix.
# Written without access to your files, so not run end-to-end.
############################################################

library(sf); library(terra); library(raster); library(fields)
library(rnaturalearth); library(rnaturalearthdata); library(ggplot2); library(ggspatial)

# ---- 1. Read the ADMIXTURE Q file (first column = sample name) ------------
q_file <- "admixture_K5_named.Q"          # <-- your file with names
adm <- read.table(q_file, header = FALSE, sep = "", row.names = 1,
                  stringsAsFactors = FALSE)
Q <- as.matrix(adm)
colnames(Q) <- paste0("X", seq_len(ncol(Q)))
Q <- Q / rowSums(Q)                       # rows sum to exactly 1

# ---- 2. Match to coordinates BY NAME (never by row position) --------------
cf <- read.table("coords_withname.coords", header = FALSE, sep = ";",
                 col.names = c("Ind", "lat", "long"), stringsAsFactors = FALSE)
cf$Ind <- trimws(cf$Ind)

miss1 <- setdiff(rownames(Q), cf$Ind)     # in Q, not in coords
miss2 <- setdiff(cf$Ind, rownames(Q))     # in coords, not in Q
if (length(miss1) || length(miss2)) {
  print(miss1); print(miss2)
  stop("Sample names differ between the Q file and the coords file.")
}
cf <- cf[match(rownames(Q), cf$Ind), ]    # put coords in Q's row order
stopifnot(identical(cf$Ind, rownames(Q)))
long_lat <- as.matrix(cf[, c("long", "lat")])
stopifnot(!anyNA(long_lat))
summary(long_lat)                         # long ~ -51..-42, lat ~ -29.5..-20.5

Q_matrix <- as.qmatrix(Q)                 # class expected by the tess3 plotting code

# ---- 3. Colours: one per ADMIXTURE column ---------------------------------
# Column order comes from ADMIXTURE and is arbitrary. In your file:
#   X1 = lin3 (NM, SM, CAP)    X2 = lin6 (BE)       X3 = lin7 (COSC, ESSC, ESRS)
#   X4 = lin5/lin7 (DEV, NPR)  X5 = lin4 (BSDMRJ; SDO3_lin2 is X1/X5 mixed)
# Edit the colours so each lineage keeps the colour used in your other figures.
cluster_colors <- c(X1 = "#c9c7e1ff", X2 = "#f1867eff", X3 = "#f5deadff",
                    X4 = "#9dc66eff", X5 = "#ffa3d4ff")

# ---- 4. Choose kriging range (theta, in degrees) by leave-one-out ---------
#loo_rmse <- function(theta) {
#  err <- sapply(seq_len(nrow(Q)), function(i)
#    sapply(seq_len(ncol(Q)), function(k) {
#      fit <- fields::Krig(long_lat[-i, ], Q[-i, k], theta = theta)
#      predict(fit, long_lat[i, , drop = FALSE]) - Q[i, k]
#    }))
#  sqrt(mean(err^2))
#}
#thetas <- c(0.5, 1, 2, 3, 5, 10, 20)
#cv <- sapply(thetas, loo_rmse)
#print(data.frame(theta = thetas, LOO_RMSE = cv))
#best_theta <- thetas[which.min(cv)]
## best_theta <- 2    # <-- or set it by hand: smaller = more local, larger = smoother
#cat("Using theta =", best_theta, "\n")

# ---- 5. Interpolate each cluster over the species range -------------------
range <- st_read("./smoothed_speluncaeonly_dist.shp", quiet = TRUE)

genoscape_brick <- tess3Q_map_rasters(
  x = Q_matrix, coord = long_lat, map.polygon = range,
  window = extent(range)[1:4], resolution = c(1000, 1000),
  col.palette = CreatePalette(cluster_colors, length(cluster_colors)),
  interpolation.model = FieldsKrigModel(5))
names(genoscape_brick) <- colnames(Q)

# kriged layers can be < 0 or not sum to 1: clamp and renormalise
Qr <- terra::rast(genoscape_brick)
Qr <- terra::clamp(Qr, lower = 0, values = TRUE)
Qr <- Qr / sum(Qr)

# ---- 6. Colour = sum_k Q_k * RGB_k (smooth mixing, no thresholds) ---------
rgbm <- col2rgb(cluster_colors[colnames(Q)])
mix <- function(row) Reduce(`+`, lapply(seq_len(nlyr(Qr)), function(k) Qr[[k]] * rgbm[row, k]))
rgba <- c(mix(1), mix(2), mix(3)); names(rgba) <- c("red", "green", "blue")
rgba <- c(rgba); names(rgba)[4]
terra::crs(rgba) <- "+proj=longlat +datum=WGS84 +no_defs"

lamproj <- "+proj=laea +lat_0=-15 +lon_0=-55 +datum=WGS84 +units=m +no_defs"
genoscape_projected <- terra::project(rgba, lamproj, method = "bilinear")

# ---- 7. Basemap (skip the ne_download lines if these objects exist) -------
if (!exists("coastlines")) coastlines <- ne_download(scale = 10, type = "coastline", category = "physical", returnclass = "sf")
if (!exists("countries"))  countries  <- ne_download(scale = 10, type = "admin_0_boundary_lines_land", category = "cultural", returnclass = "sf")
if (!exists("states"))     states     <- ne_download(scale = 10, type = "admin_1_states_provinces_lines", category = "cultural", returnclass = "sf")
if (!exists("lakes"))      lakes      <- ne_download(scale = 10, type = "lakes", category = "physical", returnclass = "sf")

range_proj <- st_transform(range, st_crs(lamproj))
bb <- st_bbox(range_proj)
xr <- bb$xmax - bb$xmin; yr <- bb$ymax - bb$ymin
coord_limits <- list(xlim = c(bb$xmin - 1.5 * xr, bb$xmax + 1.5 * xr),
                     ylim = c(bb$ymin - 0.3 * yr, bb$ymax + 0.3 * yr))
site_coords_sf <- st_as_sf(cf, coords = c("long", "lat"), crs = 4326)

# ---- 8. Map ---------------------------------------------------------------
pdf("SpeluncaeOnly_AdmixMap_ADMIXTURE.pdf")
print(
  ggplot() +
    ggspatial::layer_spatial(genoscape_projected) +
    geom_sf(data = countries,  fill = NA, linewidth = 0.25) +
    geom_sf(data = coastlines, fill = NA, linewidth = 0.1225) +
    geom_sf(data = states,     fill = NA, linewidth = 0.1225) +
    geom_sf(data = lakes,      fill = "lightblue") +
    geom_sf(data = site_coords_sf, fill = "#393939ff", shape = 21,
            color = "#d3d3d3ff", size = 1, stroke = 0.2, alpha=1) +
    theme_void() +
    coord_sf(crs = st_crs(lamproj), xlim = coord_limits$xlim,
             ylim = coord_limits$ylim, expand = FALSE))
dev.off()

# ---- 9. Barplot of the same matrix, for a side-by-side check --------------
pdf("admixture_K5_barplot.pdf", width = 10, height = 4)
barplot(t(Q), col = cluster_colors, border = NA, space = 0, las = 2,
        cex.names = 0.5, ylab = "Ancestry proportions")
dev.off()
