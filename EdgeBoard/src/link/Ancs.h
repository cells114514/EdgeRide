#pragma once
#include "Notice.h"
#include <NimBLEDevice.h>
#include "nimble/porting/nimble/include/nimble/nimble_port.h"

namespace notice {
// All GATT state lives on the NimBLE host task. Only the visible item crosses tasks.
static QueueHandle_t visible;
static ble_npl_callout timer;
static uint16_t conn=0xffff,first,last,source,data,control,sourceEnd,dataEnd,cccd;
static bool ready,busy,cancelled,writing;
static uint8_t buffer[512],count;
static size_t used;
static Item active;
struct Request {uint32_t uid;bool call;};
static Request waiting[8];
static NimBLEUUID service("7905F431-B5CE-4E99-A40F-4B1E122D00D0");
static NimBLEUUID ns("9FBF120D-6301-42D9-8C58-25E699A21DBD");
static NimBLEUUID ds("22EAC6E9-24D6-4BB5-BE44-B36ACE7C7BFB");
static NimBLEUUID cp("69D1D8F3-45E1-49A8-9821-9BBDFDAAD9D9");
bool current(Item& item){return visible && xQueuePeek(visible,&item,0)==pdTRUE;}
void dismiss(){if(visible)xQueueReset(visible);}
static void schedule(unsigned ms){
  ble_npl_callout_reset(&timer,ble_npl_time_ms_to_ticks32(ms));
}
static void retry(){
  ready=busy=writing=false;
  count=0;
  dismiss();
  if(conn!=0xffff)schedule(15000);
}
static void next();
static int written(uint16_t h,const ble_gatt_error* err,ble_gatt_attr*,void*){
  if(h!=conn)return 0;
  writing=false;
  if(err->status)busy=false;
  next();
  return 0;
}
static void next(){
  if(busy || writing || !ready)return;
  ble_npl_callout_stop(&timer);
  while(count){
    active={};
    active.uid=waiting[0].uid;
    active.call=waiting[0].call;
    --count;
    memmove(waiting,waiting+1,count*sizeof(Request));
    uint8_t cmd[]={0,0,0,0,0,0,1,96,0,3,144,0};
    memcpy(cmd+1,&active.uid,4);
    used=0;
    cancelled=false;
    if(!ble_gattc_write_flat(conn,control,cmd,sizeof cmd,written,nullptr)){
      busy=writing=true;
      schedule(5000);
      return;
    }
  }
}
static void event(const uint8_t* e){
  uint32_t uid;
  memcpy(&uid,e+4,4);
  if(e[0]==1 && !(e[1]&5))return;
  if(busy && active.uid==uid)cancelled=true;
  for(int i=count-1;i>=0;i--)if(waiting[i].uid==uid){
    --count;
    memmove(waiting+i,waiting+i+1,(count-i)*sizeof(Request));
  }
  Item old;
  if(current(old) && old.uid==uid)dismiss();
  if(!alert(e))return;
  bool call=e[2]==1;
  if(count==8 && !call)return;
  if(call){
    if(count==8)--count;
    memmove(waiting+1,waiting,count*sizeof(Request));
  }
  waiting[call?0:count]={uid,call};
  ++count;
  next();
}
static int gap(ble_gap_event* ev,void*){
  if(ev->type!=BLE_GAP_EVENT_NOTIFY_RX)return 0;
  auto& rx=ev->notify_rx;
  if(rx.conn_handle!=conn || !ready)return 0;
  size_t n=OS_MBUF_PKTLEN(rx.om);
  if(rx.attr_handle==source && n==8){
    uint8_t e[8];
    if(!os_mbuf_copydata(rx.om,0,n,e))event(e);
  }else if(rx.attr_handle==data && busy){
    if(n>sizeof buffer-used || os_mbuf_copydata(rx.om,0,n,buffer+used))return 0;
    used+=n;
    auto result=decode(buffer,used,active);
    if(result==More)return 0;
    if(result==Complete && !cancelled){
      Item old;
      active.since=millis();
      if(active.call || !current(old) || !old.call)xQueueOverwrite(visible,&active);
    }
    busy=false;
    next();
  }
  return 0;
}
static void subscribe(uint16_t value,uint16_t end);
static int subscribed(uint16_t h,const ble_gatt_error* err,ble_gatt_attr*,void* arg){
  if(h!=conn)return 0;
  if(err->status){
    // Do not repeatedly ask for authorization after a refusal.
    if(err->status!=BLE_HS_ATT_ERR(BLE_ATT_ERR_INSUFFICIENT_AUTHOR))retry();
  }else if(arg)subscribe(source,sourceEnd);
  else ready=true;
  return 0;
}
static int descriptor(uint16_t h,const ble_gatt_error* err,uint16_t value,const ble_gatt_dsc* d,void* arg){
  if(h!=conn)return 0;
  if(!err->status){
    if(ble_uuid_u16(&d->uuid.u)==0x2902)cccd=d->handle;
  }else{
    uint8_t enable[]={1,0};
    if(err->status!=BLE_HS_EDONE || !cccd ||
       ble_gattc_write_flat(h,cccd,enable,2,subscribed,arg))retry();
  }
  return 0;
}
static void subscribe(uint16_t value,uint16_t end){
  cccd=0;
  if(ble_gattc_disc_all_dscs(conn,value,end,descriptor,value==data?&data:nullptr))retry();
}
static int characteristic(uint16_t h,const ble_gatt_error* err,const ble_gatt_chr* c,void*){
  if(h!=conn)return 0;
  if(!err->status){
    if(source && sourceEnd==last)sourceEnd=c->def_handle-1;
    if(data && dataEnd==last)dataEnd=c->def_handle-1;
    if(!ble_uuid_cmp(&c->uuid.u,&ns.getNative()->u))source=c->val_handle;
    if(!ble_uuid_cmp(&c->uuid.u,&ds.getNative()->u))data=c->val_handle;
    if(!ble_uuid_cmp(&c->uuid.u,&cp.getNative()->u))control=c->val_handle;
  }else if(err->status==BLE_HS_EDONE && source && data && control)subscribe(data,dataEnd);
  else retry();
  return 0;
}
static int found(uint16_t h,const ble_gatt_error* err,const ble_gatt_svc* svc,void*){
  if(h!=conn)return 0;
  if(!err->status){
    first=svc->start_handle;
    dataEnd=sourceEnd=last=svc->end_handle;
  }else if(err->status!=BLE_HS_EDONE || !first ||
           ble_gattc_disc_all_chrs(h,first,last,characteristic,nullptr))retry();
  return 0;
}
static void tick(ble_npl_event*){
  if(conn==0xffff)return;
  if(ready){
    if(busy && !writing){busy=false;next();}
    else if(writing)schedule(1000);
    return;
  }
  first=source=data=control=0;
  if(ble_gattc_disc_svc_by_uuid(conn,&service.getNative()->u,found,nullptr))retry();
}
static void stop(){
  conn=0xffff;
  ble_npl_callout_stop(&timer);
  retry();
}
static void start(uint16_t h){
  if(!visible || h==conn)return;
  stop();
  conn=h;
  schedule(600);
}
static void init(){
  visible=xQueueCreate(1,sizeof(Item));
  ble_npl_callout_init(&timer,nimble_port_get_dflt_eventq(),tick,nullptr);
  NimBLEDevice::setCustomGapHandler(gap);
}
}
