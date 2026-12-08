// Starts each command many times with posix_spawn, taking the commands in turn so that drift in the
// machine's load falls on all of them alike, and prints the median, the mean and the 90th percentile
// of the time from spawn to exit.
//
// Usage: spawnbench runs command...
// A command is a path followed by its arguments, separated by single spaces.
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>

/// The most arguments a command may have, its path included.
#define MAX_ARGS 16

/// Starts of each command that run before timing begins and are not counted.
#define WARMUP_RUNS 20

extern char **environ;

/// A command split into the argument vector posix_spawn takes, with the label it is reported under.
struct command {
  const char *label;
  char *argv[MAX_ARGS + 1];
};

/// Splits `text` at spaces into `command`. The label is `text` from the last `/` of its first word.
static void parse(const char *text, struct command *command) {
  size_t first = strcspn(text, " ");
  command->label = text;
  for (size_t i = 0; i < first; i++)
    if (text[i] == '/') command->label = text + i + 1;

  char *copy = strdup(text), *rest = NULL;
  int argc = 0;
  for (char *word = strtok_r(copy, " ", &rest); word && argc < MAX_ARGS; word = strtok_r(NULL, " ", &rest))
    command->argv[argc++] = word;
  command->argv[argc] = NULL;
}

static int compare(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}

/// Starts `command` with its output discarded, waits for it to exit and returns the time taken in ms.
static double run(const struct command *command, const posix_spawn_file_actions_t *actions) {
  struct timespec start, end;
  pid_t pid;
  int status;
  clock_gettime(CLOCK_MONOTONIC_RAW, &start);
  if (posix_spawn(&pid, command->argv[0], actions, NULL, command->argv, environ) != 0) {
    perror(command->argv[0]);
    exit(1);
  }
  waitpid(pid, &status, 0);
  clock_gettime(CLOCK_MONOTONIC_RAW, &end);
  return (double)(end.tv_sec - start.tv_sec) * 1e3 + (double)(end.tv_nsec - start.tv_nsec) / 1e6;
}

int main(int argc, char **argv) {
  if (argc < 3 || atoi(argv[1]) < 1) {
    fprintf(stderr, "usage: %s runs command...\n", argv[0]);
    return 2;
  }
  int runs = atoi(argv[1]), count = argc - 2;
  struct command *commands = calloc((size_t)count, sizeof *commands);
  double *times = calloc((size_t)runs * (size_t)count, sizeof *times);
  for (int j = 0; j < count; j++) parse(argv[2 + j], &commands[j]);

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0);

  for (int i = 0; i < WARMUP_RUNS; i++)
    for (int j = 0; j < count; j++) run(&commands[j], &actions);
  for (int i = 0; i < runs; i++)
    for (int j = 0; j < count; j++) times[(size_t)j * runs + i] = run(&commands[j], &actions);

  for (int j = 0; j < count; j++) {
    double *t = times + (size_t)j * runs, sum = 0;
    qsort(t, (size_t)runs, sizeof *t, compare);
    for (int i = 0; i < runs; i++) sum += t[i];
    printf("%-22s median %5.2f  mean %5.2f  p90 %5.2f ms\n", commands[j].label, t[runs / 2], sum / runs,
           t[runs * 9 / 10]);
  }
  return 0;
}
