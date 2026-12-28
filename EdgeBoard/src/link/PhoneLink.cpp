// ES3N28P subset of EdgeESP PhoneLink. Preserve the NUS service and RX.
// Only accept authenticated positioning, explicit recording and page commands.
#include "link/PhoneLink.h"
#include "config.h"
#include <NimBLEDevice.h>
#include "Ancs.h"
#include "NavTransfer.h"
PhoneLink g_phone;
static PhoneGps gpsStream;
static QueueHandle_t commands,clockQueue,lightQueue;
static SemaphoreHandle_t guard;
static NimBLECharacteristic* state;
static volatile bool regionsUI=false,dualCity=false,localRoads=false,roadNames=false,diagnosticsEnabled=false,extended=false,linked=false;
static uint32_t pin;
class ServerCb : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* srv,ble_gap_conn_desc* d) override {
    // Keep the PIN visible until the phone completes secure pairing.
    linked=d->sec_state.encrypted && d->sec_state.authenticated;
    if(linked)notice::start(d->conn_handle);
    srv->updateConnParams(d->conn_handle,24,40,0,400);
  }
  void onAuthenticationComplete(ble_gap_conn_desc* d) override {
    linked=d->sec_state.encrypted && d->sec_state.authenticated;
    if(linked)notice::start(d->conn_handle);
  }
  void onDisconnect(NimBLEServer*) override {
    notice::stop();
    regionsUI=dualCity=false;localRoads=false;roadNames=false;diagnosticsEnabled=false;extended=false;linked=false;navrx::reset();
    xSemaphoreTake(guard,portMAX_DELAY);
    gpsStream.reset();xQueueReset(commands);
    xSemaphoreGive(guard);
    NimBLEDevice::startAdvertising();
  }
  uint32_t onPassKeyRequest() override {return pin;}
};
class RxCb : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* chr) override {
    std::string v=chr->getValue();
    if(v.size()>=4 && uint8_t(v[0])==0xa5){
      static uint32_t began=0,bytes=0;
      if(v[1]==0){began=millis();bytes=0;}
      if(v[1]==0 || v[1]==1)bytes+=v.size()-4;
      navrx::feed((const uint8_t*)v.data(),v.size());
      if(v[1]==2){g_phone.lastBytes=bytes;g_phone.lastDuration=millis()-began;}
      return;
    }
    if(v.size()==3 && v[0]=='B' && (v[2]==0 || v[2]==1)){
      Backlight value{uint8_t(v[1]),v[2]!=0};
      if(lightQueue && value.valid())xQueueOverwrite(lightQueue,&value);
      return;
    }
#if MULTI_SD
#if MULTI_SD
    if(v=="UI20"){regionsUI=roadNames=extended=diagnosticsEnabled=true;return;}
#endif
    if(v=="UI17"){dualCity=roadNames=extended=diagnosticsEnabled=true;return;}
#endif
    if(v=="UI15"){localRoads=true;roadNames=extended=diagnosticsEnabled=true;return;}

    if(v=="UI5" || v=="UI9"){diagnosticsEnabled=v=="UI9";extended=true;return;}
    if(v.size()==10){
      PhoneClock value;
      if(clockQueue && value.decode((const uint8_t*)v.data(),v.size(),millis()))
        xQueueOverwrite(clockQueue,&value);
      return;
    }
    xSemaphoreTake(guard,portMAX_DELAY);
    if(v.size()==20)gpsStream.feed((const uint8_t*)v.data(),v.size(),millis());
    else if(v=="END")gpsStream.reset();
    else {
      auto cmd=v=="PLAY"?PhoneCommand::Play:
        v=="OVERVIEW"?PhoneCommand::Overview:
        v=="FOLLOW"?PhoneCommand::Follow:
        v=="NORTH"?PhoneCommand::North:
        v=="HEADING"?PhoneCommand::Heading:
        v=="AUTOZOOM"?PhoneCommand::AutoZoom:
        v=="CLOSEUP"?PhoneCommand::CloseUp:
        v=="WIDE"?PhoneCommand::Wide:
        v=="STATS"?PhoneCommand::Stats:
        v=="HISTORY"?PhoneCommand::History:
        v=="DEVICE"?PhoneCommand::DevicePage:
        v=="LINK"?PhoneCommand::LinkPage:
        v=="PAUSE"?PhoneCommand::Pause:
        v=="RESUME"?PhoneCommand::Resume:
        v=="START"?PhoneCommand::Start:v=="STOP"?PhoneCommand::Stop:
        v=="RECALL"?PhoneCommand::Recall:v=="FIX"?PhoneCommand::Fix:v=="TRACK"?PhoneCommand::Track:
        v=="SPEED"?PhoneCommand::Speed:PhoneCommand::None;
      if(cmd!=PhoneCommand::None)xQueueSend(commands,&cmd,0);
    }
    xSemaphoreGive(guard);
  }
};
static ServerCb serverCb;
static RxCb rxCb;
bool PhoneLink::takeClock(PhoneClock& value){
  return clockQueue && xQueueReceive(clockQueue,&value,0)==pdTRUE;
}
bool PhoneLink::takeLight(Backlight& value){
  return lightQueue && xQueueReceive(lightQueue,&value,0)==pdTRUE;
}
void PhoneLink::begin(){
  navrx::completed=xQueueCreate(2,sizeof(uint8_t*));
  lightQueue=xQueueCreate(1,sizeof(Backlight));
  clockQueue=xQueueCreate(1,sizeof(PhoneClock));
  guard=xSemaphoreCreateMutex();commands=xQueueCreate(8,sizeof(PhoneCommand));
  NimBLEDevice::init(DEVICE_NAME);
  notice::init();
  pin=100000+esp_random()%900000;
  NimBLEDevice::setSecurityAuth(true,true,true);
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_DISPLAY_ONLY);
  NimBLEDevice::setSecurityPasskey(pin);
  auto srv=NimBLEDevice::createServer();
  srv->setCallbacks(&serverCb);
  auto nus=srv->createService(NUS_SERVICE_UUID);
  auto rx=nus->createCharacteristic(NUS_RX_UUID,NIMBLE_PROPERTY::WRITE|NIMBLE_PROPERTY::WRITE_AUTHEN);
  rx->setCallbacks(&rxCb);
  state=nus->createCharacteristic("6E400004-B5A3-F393-E0A9-E50E24DCCA9E",NIMBLE_PROPERTY::READ|NIMBLE_PROPERTY::READ_AUTHEN);
  state->setValue((const uint8_t*)"G1:0",4);nus->start();
  auto adv=NimBLEDevice::getAdvertising();
  adv->addServiceUUID(NUS_SERVICE_UUID);adv->setScanResponse(true);adv->setName(DEVICE_NAME);adv->start();
}
uint32_t PhoneLink::code() const{return pin;}
bool PhoneLink::connected() const{return linked;}
PhonePosition PhoneLink::position() const{
  xSemaphoreTake(guard,portMAX_DELAY);
  auto p=gpsStream.position();
  xSemaphoreGive(guard);
  return p;
}
void PhoneLink::cut(){
  xSemaphoreTake(guard,portMAX_DELAY);gpsStream.cut();xSemaphoreGive(guard);
}
WheelSample PhoneLink::sample(GpsFix& f,bool wheel){
  xSemaphoreTake(guard,portMAX_DELAY);
  auto result=gpsStream.sample(millis(),f,wheel);
  xSemaphoreGive(guard);return result;
}
PhoneCommand PhoneLink::takeCommand(){
  PhoneCommand c=PhoneCommand::None;xQueueReceive(commands,&c,0);return c;
}
void PhoneLink::diagnostics(char* out,size_t size){
  xSemaphoreTake(guard,portMAX_DELAY);
  auto& g=gpsStream;
  uint32_t n=g.frames,a=g.rejected[0],b=g.rejected[1],c=g.rejected[2],d=g.rejected[3],r=g.lastReason;
  int age=g.age(millis());
  xSemaphoreGive(guard);
  snprintf(out,size,",%u,%u,%u,%u,%u,%u,%d,%u",n,n-a-b-c-d,a,b,c,d,age,r);
}
void PhoneLink::status(bool recording,bool sd,bool fix,bool wheel,bool demo,Backlight light){
  char s[256];
  snprintf(s,sizeof s,"G1:%u",recording+2*sd+4*fix+8*wheel+16*demo+light.packed()+(1U<<13)+(uint32_t(routeStamp)<<14));
  if(extended)strcat(s,details);
  if(diagnosticsEnabled)diagnostics(s+strlen(s),sizeof(s)-strlen(s));
  if(regionsUI)snprintf(s+strlen(s),sizeof(s)-strlen(s),",%d",mapSlot<0?1128:1000+mapSlot);
  else if(dualCity)strcat(s,mapReady?",17":mapSlot==1?",18":",19");
  else if(roadNames)strcat(s,localRoads && mapReady?",15":",16");
  state->setValue((const uint8_t*)s,strlen(s));
}

bool PhoneLink::takeRoute(uint8_t*& data){
  return navrx::completed && xQueueReceive(navrx::completed,&data,0)==pdTRUE;
}
