// A probe for decision 0005, not part of keystow: what macOS does when a file is created or renamed where a symbolic
// link or another file already stands. It works only inside the empty directory given as its argument, on files that
// hold no secret.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <unistd.h>

static const char *result(int rc) { return rc == 0 ? "succeeds" : strerror(errno); }

static void make(const char *name, const char *text) {
  int fd = open(name, O_CREAT | O_WRONLY | O_TRUNC, 0600);
  if (fd < 0 || write(fd, text, strlen(text)) < 0) { perror(name); exit(1); }
  close(fd);
}

static const char *kind(const char *name) {
  struct stat st;
  if (lstat(name, &st) != 0) return "absent";
  return S_ISLNK(st.st_mode) ? "a symbolic link" : S_ISREG(st.st_mode) ? "a regular file" : "something else";
}

static long long size(const char *name) {
  struct stat st;
  return stat(name, &st) == 0 ? (long long)st.st_size : -1;
}

int main(int argc, char **argv) {
  if (argc != 2 || chdir(argv[1]) != 0) { fprintf(stderr, "usage: probe EMPTY-DIRECTORY\n"); return 2; }
  struct statfs fs;
  statfs(".", &fs);
  printf("file system: %s\n", fs.f_fstypename);

  printf("\n1. rename(2) onto a symbolic link that points at a file\n");
  make("target", "old");
  symlink("target", "link");
  make("new", "newer text");
  printf("   rename(new, link): %s\n", result(rename("new", "link")));
  printf("   link is now %s of %lld bytes; target still holds %lld bytes\n", kind("link"), size("link"),
         size("target"));

  printf("\n2. renamex_np(2) with RENAME_EXCL\n");
  make("a", "a");
  make("existing", "existing");
  printf("   onto an existing file:            %s\n", result(renamex_np("a", "existing", RENAME_EXCL)));
  symlink("existing", "to-file");
  printf("   onto a link to a file:            %s\n", result(renamex_np("a", "to-file", RENAME_EXCL)));
  symlink("nowhere", "dangling");
  printf("   onto a link that points nowhere:  %s\n", result(renamex_np("a", "dangling", RENAME_EXCL)));
  printf("   onto a free name:                 %s\n", result(renamex_np("a", "free", RENAME_EXCL)));
  printf("   the link that points nowhere is still %s, and nowhere is %s\n", kind("dangling"), kind("nowhere"));

  printf("\n3. open(2) with O_CREAT | O_EXCL\n");
  int fd = open("dangling", O_CREAT | O_EXCL | O_WRONLY, 0600);
  printf("   on a link that points nowhere:    %s\n", fd >= 0 ? "succeeds" : strerror(errno));
  if (fd >= 0) close(fd);
  printf("   nowhere is %s\n", kind("nowhere"));

  printf("\n4. the mode of a new file, with a umask of 022 and of 077\n");
  for (int i = 0; i < 2; i++) {
    mode_t mask = i == 0 ? 022 : 077;
    umask(mask);
    const char *name = i == 0 ? "mode-022" : "mode-077";
    fd = open(name, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
    struct stat st;
    fstat(fd, &st);
    printf("   umask %03o, open(..., 0600): mode %03o before the first byte is written\n", mask, st.st_mode & 0777);
    close(fd);
  }

  printf("\n5. link(2) onto an existing name, as another way to refuse one\n");
  make("b", "b");
  printf("   link(b, existing): %s\n", result(link("b", "existing")));
  printf("   link(b, dangling): %s\n", result(link("b", "dangling")));

  printf("\n6. a name claimed with O_CREAT | O_EXCL, then given a finished file by rename(2)\n");
  umask(022);
  fd = open("claimed", O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
  printf("   open(claimed, O_CREAT | O_EXCL | O_NOFOLLOW, 0600): %s\n", fd >= 0 ? "succeeds" : strerror(errno));
  if (fd >= 0) close(fd);
  make("finished", "a finished file");
  printf("   rename(finished, claimed): %s\n", result(rename("finished", "claimed")));
  struct stat claimed;
  stat("claimed", &claimed);
  printf("   claimed is now %s of %lld bytes with mode %03o, and finished is %s\n", kind("claimed"), size("claimed"),
         claimed.st_mode & 0777, kind("finished"));
  return 0;
}
