#include "../src/link/PhoneClock.h"
#include <cassert>
int main(){
 PhoneClock c{};
 uint8_t d[]={84,49,0,210,73,107,125,0,224,1};
 assert(c.decode(d,10,42)&&c.utc==1800000000&&c.offset==480&&c.ms==125&&c.received==42);
 d[8]=212;d[9]=254;assert(c.decode(d,10,47)&&c.offset==-300);
 assert(!c.decode(d,9,0));d[7]=4;assert(!c.decode(d,10,0));
 d[7]=0;d[9]=10;assert(!c.decode(d,10,0));
}
