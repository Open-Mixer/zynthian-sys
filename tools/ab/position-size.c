/*
 * jack_position_t as the installed headers lay it out, and how many bytes jack_transport_query() writes into a 256-byte
 * buffer filled with 0xAB. On aarch64 jack2's systemdeps.h leaves the struct unpacked (144 bytes, unique_2 at 136);
 * JACK-Client declares it packed (136 bytes, unique_2 at 128), so a libjack that writes the whole struct writes 8 bytes
 * past JACK-Client's buffer.
 *
 *   cc -O0 -o position-size position-size.c -ljack && ./position-size
 *
 * Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
 * SPDX-License-Identifier: GPL-2.0-or-later
 */
#include <jack/jack.h>
#include <jack/transport.h>
#include <stdio.h>
#include <string.h>
#include <stddef.h>
#include <unistd.h>
int main(void){
  printf("sizeof(jack_position_t)=%zu offsetof(unique_2)=%zu offsetof(padding)=%zu\n", sizeof(jack_position_t), offsetof(jack_position_t,unique_2), offsetof(jack_position_t,padding));
  jack_client_t *c = jack_client_open("tq-c", JackNoStartServer, NULL);
  if(!c){puts("no server");return 1;}
  jack_activate(c);
  unsigned char buf[256];
  memset(buf,0xAB,sizeof buf);
  jack_transport_start(c); usleep(500000);
  jack_transport_state_t st = jack_transport_query(c,(jack_position_t*)buf);
  jack_position_t *p=(jack_position_t*)buf;
  int over=0; for(size_t i=0;i<sizeof buf;i++) if(buf[i]!=0xAB) over=i+1;
  printf("state=%d frame=%u unique_1=%llu unique_2=%llu valid=0x%x highest byte written=%d\n", st, p->frame,(unsigned long long)p->unique_1,(unsigned long long)p->unique_2,p->valid,over);
  jack_transport_stop(c); jack_client_close(c); return 0;
}
