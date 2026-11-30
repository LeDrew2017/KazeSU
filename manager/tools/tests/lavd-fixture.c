/* SPDX-License-Identifier: GPL-3.0-or-later */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static volatile sig_atomic_t running = 1;
static void stop(int sig) { (void)sig; running = 0; }
static void state(const char *value) {
    FILE *fp = fopen(getenv("LAVD_TEST_STATE"), "w");
    if (!fp) exit(2);
    fputs(value, fp);
    fclose(fp);
}
int main(void) {
    signal(SIGINT, stop);
    signal(SIGTERM, stop);
    if (getenv("LAVD_TEST_FAIL")) return 3;
    state("enabled\n");
    while (running) usleep(10000);
    state("disabled\n");
    return 0;
}
