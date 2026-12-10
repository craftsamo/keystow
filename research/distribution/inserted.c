// A library that names the program it was loaded into, to show where `DYLD_INSERT_LIBRARIES` took effect.
#include <stdio.h>
#include <stdlib.h>

__attribute__((constructor)) static void loaded(void) {
  fprintf(stderr, "inserted into %s\n", getprogname());
}
