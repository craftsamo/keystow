// Stands for the command that a launcher starts. It names each variable that reached it, of the two kinds that
// `run.zsh` sets: those of dyld and those of the probe. It prints names and never a value.
#include <stdio.h>
#include <string.h>

extern char **environ;

static const char *const prefixes[] = {"DYLD_", "KEYSTOW_PROBE_"};

int main(void) {
  for (char **entry = environ; *entry; entry++) {
    const char *equals = strchr(*entry, '=');
    if (!equals) continue;
    for (size_t index = 0; index < sizeof prefixes / sizeof prefixes[0]; index++) {
      if (strncmp(*entry, prefixes[index], strlen(prefixes[index])) == 0) {
        printf("started sees %.*s\n", (int)(equals - *entry), *entry);
      }
    }
  }
  return 0;
}
