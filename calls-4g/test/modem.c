// SPDX-FileCopyrightText: Chariox contributors
// SPDX-License-Identifier: GPL-2.0-only
// Stands in for the modem's socket: the program under test talks to the test's own client over two files.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
static struct sockaddr_un at(const char *n) { struct sockaddr_un a = { .sun_family = AF_UNIX }; snprintf(a.sun_path, sizeof a.sun_path, "%s/%s", getenv("FAKE_QRTR"), n); return a; }
int qrtr_open(int port) { struct sockaddr_un a = at("server"); int fd = socket(AF_UNIX, SOCK_DGRAM, 0); return bind(fd, (void *)&a, sizeof a) ? -1 : fd; }
int qrtr_new_server(int fd, uint32_t s, uint16_t v, uint16_t i) { fprintf(stderr, "service %u\n", s); return 0; }
int qrtr_recvfrom(int fd, void *b, unsigned n, uint32_t *node, uint32_t *port) { *node = 0; *port = 99; int r = recv(fd, b, n, 0); return r < 0 ? -errno : r; }
int qrtr_sendto(int fd, uint32_t node, uint32_t port, const void *b, unsigned n) { struct sockaddr_un a = at("client"); int r = sendto(fd, b, n, 0, (void *)&a, sizeof a); return r < 0 ? -errno : 0; }
