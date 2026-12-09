// Starts each case many times with posix_spawn from its own working directory, taking the cases in turn so that
// drift in the machine's load falls on all of them alike, and prints the median, the mean and the 90th percentile of
// the time from spawn to exit. It is research/startup/spawnbench.c with a label and a working directory per case, and
// it counts the starts that do not exit with 0.
//
// Usage: launchbench runs case...
// A case is a label, a working directory, and a path followed by its arguments, separated by single spaces.
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>

/// The most arguments a case may have, its path included.
#define MAX_ARGS 16

/// Starts of each case that run before timing begins and are not counted.
#define WARMUP_RUNS 20

extern char **environ;

/// A case: the label it is reported under, the argument vector posix_spawn takes, and the actions that discard its
/// output and move it to its working directory.
struct bench_case {
  const char *label;
  char *argv[MAX_ARGS + 1];
  posix_spawn_file_actions_t actions;
  int failures;
};

/// Splits `text` at spaces into a label, a working directory and the argument vector of `bench_case`.
static void parse(const char *text, struct bench_case *bench_case) {
  char *copy = strdup(text), *rest = NULL;
  char *label = strtok_r(copy, " ", &rest), *directory = strtok_r(NULL, " ", &rest);
  if (!label || !directory) {
    fprintf(stderr, "a case is a label, a working directory and a command: %s\n", text);
    exit(2);
  }
  bench_case->label = label;
  int argc = 0;
  for (char *word = strtok_r(NULL, " ", &rest); word && argc < MAX_ARGS; word = strtok_r(NULL, " ", &rest))
    bench_case->argv[argc++] = word;
  bench_case->argv[argc] = NULL;
  if (argc == 0) {
    fprintf(stderr, "a case names no command: %s\n", text);
    exit(2);
  }
  posix_spawn_file_actions_init(&bench_case->actions);
  posix_spawn_file_actions_addopen(&bench_case->actions, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&bench_case->actions, 2, "/dev/null", O_WRONLY, 0);
  // posix_spawn_file_actions_addchdir replaces it from macOS 26 on; this one runs on every macOS keystow supports.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  posix_spawn_file_actions_addchdir_np(&bench_case->actions, directory);
#pragma clang diagnostic pop
}

static int compare(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}

/// Starts `bench_case`, waits for it to exit and returns the time taken in ms. A start that does not exit with 0 is
/// counted as a failure.
static double run(struct bench_case *bench_case) {
  struct timespec start, end;
  pid_t pid;
  int status;
  clock_gettime(CLOCK_MONOTONIC_RAW, &start);
  if (posix_spawn(&pid, bench_case->argv[0], &bench_case->actions, NULL, bench_case->argv, environ) != 0) {
    perror(bench_case->argv[0]);
    exit(1);
  }
  waitpid(pid, &status, 0);
  clock_gettime(CLOCK_MONOTONIC_RAW, &end);
  if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) bench_case->failures++;
  return (double)(end.tv_sec - start.tv_sec) * 1e3 + (double)(end.tv_nsec - start.tv_nsec) / 1e6;
}

int main(int argc, char **argv) {
  if (argc < 3 || atoi(argv[1]) < 1) {
    fprintf(stderr, "usage: %s runs case...\n", argv[0]);
    return 2;
  }
  int runs = atoi(argv[1]), count = argc - 2;
  struct bench_case *cases = calloc((size_t)count, sizeof *cases);
  double *times = calloc((size_t)runs * (size_t)count, sizeof *times);
  for (int j = 0; j < count; j++) parse(argv[2 + j], &cases[j]);

  for (int i = 0; i < WARMUP_RUNS; i++)
    for (int j = 0; j < count; j++) run(&cases[j]);
  for (int j = 0; j < count; j++) cases[j].failures = 0;
  for (int i = 0; i < runs; i++)
    for (int j = 0; j < count; j++) times[(size_t)j * runs + i] = run(&cases[j]);

  for (int j = 0; j < count; j++) {
    double *t = times + (size_t)j * runs, sum = 0;
    qsort(t, (size_t)runs, sizeof *t, compare);
    for (int i = 0; i < runs; i++) sum += t[i];
    printf("%-10s median %6.2f  mean %6.2f  p90 %6.2f ms", cases[j].label, t[runs / 2], sum / runs,
           t[runs * 9 / 10]);
    if (cases[j].failures) printf("  (%d starts did not exit with 0)", cases[j].failures);
    printf("\n");
  }
  return 0;
}
