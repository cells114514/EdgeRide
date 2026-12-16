#include <initializer_list>
#include "../src/link/Backlight.h"
#include <cassert>
int main(){
 for(int p=5;p<=100;p++)for(bool a:{true,false}){
  Backlight b{(uint8_t)p,a};assert(b.valid() && b.packed()>>6==p && bool(b.packed()&32)==a);
  assert(b.duty(89999)==b.duty() && b.duty(90000)<=b.duty());
  assert(b.duty(300000)==(a?0:b.duty()));
 }
}
