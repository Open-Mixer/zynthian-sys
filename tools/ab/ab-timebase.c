/*
 * The JACK calls zynseq makes for its clock, in C (no Python wrapper in between): become the unconditional timebase
 * master (jack_set_timebase_callback), start the transport, read the BBT a master writes from a second client, stop,
 * relocate to 0, close both. Prints one PASS/FAIL line; exit 1 on FAIL.
 *
 *   cc -O2 -o ab-timebase ab-timebase.c -ljack && ./ab-timebase
 *
 * Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
 * SPDX-License-Identifier: GPL-2.0-or-later
 */
#include <jack/jack.h>
#include <jack/transport.h>
#include <stdio.h>
#include <unistd.h>

static int process(jack_nframes_t n, void *arg) { (void)n; (void)arg; return 0; }

static void timebase(jack_transport_state_t state, jack_nframes_t n, jack_position_t *pos, int new_pos, void *arg)
{
	(void)state; (void)n; (void)new_pos; (void)arg;
	pos->valid = JackPositionBBT;
	pos->bar = 7;
	pos->beat = 3;
	pos->tick = 0;
	pos->beats_per_bar = 4;
	pos->beat_type = 4;
	pos->ticks_per_beat = 1920;
	pos->beats_per_minute = 123;
}

int main(void)
{
	jack_client_t *m = jack_client_open("ab-tb-master", JackNoStartServer, NULL);
	jack_client_t *r = jack_client_open("ab-tb-reader", JackNoStartServer, NULL);
	if (!m || !r) {
		printf("FAIL no JACK server\n");
		return 1;
	}
	jack_set_process_callback(m, process, NULL);
	int tb = jack_set_timebase_callback(m, 0, timebase, NULL);
	jack_activate(m);
	jack_activate(r);
	jack_transport_start(m);
	sleep(1);
	jack_position_t pos;
	jack_transport_state_t st = jack_transport_query(r, &pos);
	jack_nframes_t f0 = pos.frame;
	usleep(500000);
	jack_transport_query(r, &pos);
	jack_nframes_t f1 = pos.frame;
	jack_transport_stop(m);
	jack_transport_locate(m, 0);
	usleep(300000);
	jack_position_t pos2;
	jack_transport_state_t st2 = jack_transport_query(r, &pos2);
	int bbt = (pos.valid & JackPositionBBT) && pos.beats_per_minute == 123 && pos.bar == 7;
	int ok = tb == 0 && st == JackTransportRolling && f1 > f0 && bbt && st2 == JackTransportStopped;
	printf("%s timebase master %d, rolling %d, frames advanced %u, BBT valid %d (bpm %.0f bar %d), stopped %d\n",
	       ok ? "PASS" : "FAIL", tb, st == JackTransportRolling, f1 - f0, bbt, pos.beats_per_minute, pos.bar,
	       st2 == JackTransportStopped);
	jack_release_timebase(m);
	jack_deactivate(r);
	jack_deactivate(m);
	jack_client_close(r);
	jack_client_close(m);
	return ok ? 0 : 1;
}
