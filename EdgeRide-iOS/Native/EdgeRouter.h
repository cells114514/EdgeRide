#include <stdint.h>
// Coordinates in lon/lat pairs. Returns the number of points or a negative error.
int32_t edge_route(const char *directory, double fromLon, double fromLat,
                   double toLon, double toLat, double bearing,
                   double *coordinates, int32_t capacity, double *distance);
