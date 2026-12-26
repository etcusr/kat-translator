#include <cstdlib>
#include "voxnexus-mt.h"

// The shared shim allocates with native CRT. Free in the same module.
extern "C" void kat_vox_release_buffer(char *p) { std::free(p); }
extern "C" const char *kat_vox_version() { return voxnexus_mt_version(); }
