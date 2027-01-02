// SPDX-FileCopyrightText: Chariox contributors
// SPDX-License-Identifier: GPL-2.0-only
// client APN FAMILY(4|6): asks for one connection as the modem does. Prints "refused", "accepted" or "waits" (accepted, no modem to open it on).
#include <libqrtr.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include "qmi_imsd.h"
#define IMSD_START_CONNECTION 0x20
#define IMSD_AF_IPV4 0
#define IMSD_AF_IPV6 1
int main(int c, char **v) {
	struct sockaddr_un me = { .sun_family = AF_UNIX }, it = me; const char *d = getenv("FAKE_QRTR"); char buf[4096]; struct qrtr_packet p = { .data = buf, .data_len = sizeof buf };
	snprintf(me.sun_path, sizeof me.sun_path, "%s/client", d); snprintf(it.sun_path, sizeof it.sun_path, "%s/server", d); unlink(me.sun_path);
	int fd = socket(AF_UNIX, SOCK_DGRAM, 0); if (bind(fd, (void *)&me, sizeof me)) return 2;
	struct imsd_start_connection_req q = { .connection = 1, .subscription = 1 }; snprintf(q.conn_params.apn, sizeof q.conn_params.apn, "%s", v[1]); q.conn_params.apn_len = strlen(q.conn_params.apn);
	q.conn_params.ip_family = v[2][0] == '4' ? IMSD_AF_IPV4 : IMSD_AF_IPV6; q.conn_params.profile_idx_3gpp = 0xffff;
	if (qmi_encode_message(&p, QMI_REQUEST, IMSD_START_CONNECTION, 7, &q, imsd_start_connection_req_ei) < 0) return 3;
	if (sendto(fd, p.data, p.data_len, 0, (void *)&it, sizeof it) < 0) return 4;
	struct pollfd w = { .fd = fd, .events = POLLIN }; if (poll(&w, 1, 700) < 1) { puts("waits"); return 0; }
	int n = recv(fd, buf, sizeof buf, 0); struct imsd_no_op_resp r = { 0 }; unsigned txn; struct qrtr_packet a = { .data = buf, .data_len = n };
	// the error field (type 2) is the first one in both answers
	if (n < 14 || buf[7] != 2) return 5; memcpy(&r.res.err_status, buf + 10, 2); (void)txn; (void)a; puts(r.res.err_status ? "refused" : "accepted"); return 0; }
