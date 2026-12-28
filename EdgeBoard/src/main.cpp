#ifndef EDGE_ENGINEERING
#define EDGE_ENGINEERING 1
#endif
#include <driver/i2s.h>
#include <Arduino.h>
#include <LovyanGFX.hpp>
#include "config.h"
#include "Settings.h"
#include "sensors/BleSensors.h"
#include "ride/Recorder.h"
#include "CscCheck.h"

class Screen : public lgfx::LGFX_Device {
  lgfx::Bus_SPI bus;
  struct Panel : lgfx::Panel_ILI9341 {
    const uint8_t* getInitCommands(uint8_t index) const override {
      static constexpr uint8_t reset[] = {CMD_SWRESET, CMD_INIT_DELAY, 100, 0xff, 0xff};
      return index ? lgfx::Panel_ILI9341::getInitCommands(index-1) : reset;
    }
    // With MV set, MY reverses landscape X. Correct the observed horizontal mirror.
    uint8_t getMadCtl(uint8_t r) const override {
      static constexpr uint8_t orientation[] = {0x80,0x60,0x40,0xa0};
      return orientation[r & 3];
    }
  } panel;
public:
  Screen() {
    auto b = bus.config();
    b.spi_host = SPI2_HOST;
    b.pin_sclk = 12; b.pin_mosi = 11; b.pin_miso = 13; b.pin_dc = LCD_RS;
    b.freq_write = 40000000;
    bus.config(b);
    panel.setBus(&bus);
    auto p = panel.config();
    p.pin_cs = LCD_CS;
    p.pin_rst = -1; // manual pulse per hello/ili9341.py
    p.invert = true;
    p.rgb_order = false;
    panel.config(p);
    setPanel(&panel);
  }
};
static Screen lcd;
static RideComputer ride;
static Recorder recorder;
static UbloxGps gps;
static bool testing;
static uint32_t testStart, lastUpdate;
static uint8_t rotation = 1;

static void line(int x,int y,int size,const char* text,uint16_t color=0xffff) {
  lcd.setTextSize(size);
  lcd.setTextColor(color,0);
  lcd.setCursor(x,y);
  lcd.print(text);
}

#include "link/PhoneLink.h"
static int16_t clockOffset=480; // Legacy GPS-only client: China Standard Time.
static bool clockFromPhone=false;
static GpsFix phoneFix;
static bool wheelSource;
#include "Pages.h"
#include <Preferences.h>
static QueueHandle_t saveLight;
static void saveWorker(void*){
  Backlight value;
  for(;;){
    xQueueReceive(saveLight,&value,portMAX_DELAY);
    while(xQueueReceive(saveLight,&value,pdMS_TO_TICKS(900))==pdTRUE){}
    Preferences prefs;
    if(prefs.begin("edgedisplay",false)){
      prefs.putUShort("light",value.packed());
      prefs.end();
    }
  }
}
static void applyLight(Backlight next,uint32_t now){
  activity=now;asleep=false;
  ledcWrite(0,next.duty());
  if(light.packed()!=next.packed() && saveLight)xQueueOverwrite(saveLight,&next);
  light=next;
}
#include <new>
static GpsFix liveFix(){
  auto f=phoneFix.valid?phoneFix:gps.fix();
  time_t now=time(nullptr);
  if(!f.timeValid && now>1700000000){f.timeValid=true;f.unixTime=now;}
  return f;
}

#if EDGE_ENGINEERING
// Use a local parser, never feed synthetic fixes into the GATT server or a ride.
static void benchPhone() {
  PhoneGps local;
  uint8_t d[]={0x47,5,0,0xd2,0x49,0x6b,0x80,0x67,0x9c,0x12,0x40,0x53,0x65,0x48,0x58,2,0x28,0x23,24,0};
  GpsFix f;
  bool ok=local.feed(d,20,0) && local.sample(0,f,false).metres==0 && f.valid;
  d[2]=1;d[10]=0xb6;d[11]=0x55;
  ok=ok && local.feed(d,20,1000) && !local.feed(d,20,1100);
  auto s=local.sample(1200,f,false);
  ok=ok && fabs(s.metres-6)<0.1 && s.speed==6 && local.sample(6000,f,false).speed==0 && f.valid;
  ok=ok && local.sample(15999,f,false).metres==0 && f.valid && f.lastUpdateMs==1000;
  ok=ok && local.sample(16000,f,false).metres==0 && !f.valid;
  auto held=local.position();
  ok=ok && held.point.valid && !held.updating(20999) && held.updating(21000)
     && held.updating(31000);
  d[2]=32;d[1]=51;
  ok=ok && !local.feed(d,20,32000) && local.position().point.lastUpdateMs==1000;
  d[1]=25;
  ok=ok && local.feed(d,20,32000) && local.sample(32000,f,false).metres==0 && f.valid && !local.position().updating(32000);
  d[2]=33;d[1]=50;d[10]=0x40;d[11]=0x53;
  ok=ok && local.feed(d,20,33000) && local.sample(33000,f,false).metres==0 && f.valid && f.hAcc==50;
  d[2]=34;d[1]=25;d[10]=0xb6;d[11]=0x55;
  ok=ok && local.feed(d,20,34000) && local.sample(34000,f,false).metres==0;
  d[2]=35;d[10]=0x40;d[11]=0x53;
  ok=ok && local.feed(d,20,35000) && fabs(local.sample(35000,f,false).metres-6)<0.1;
  ok=ok && local.frames==8 && local.rejected[0]==1 && local.rejected[1]==1 && local.age(40000)==5000;
  d[2]=40;d[10]=0xb6;d[11]=0x55;
  ok=ok && local.feed(d,20,40000) && local.sample(40000,f,false).metres==0 && f.valid;
  d[2]=41;d[10]=0x40;d[11]=0x53;
  ok=ok && local.feed(d,20,41000) && fabs(local.sample(41000,f,false).metres-6)<0.1;
  local.reset();
  ok=ok && !local.position().point.valid && !local.position().updating(33000)
     && local.sample(33000,f,false).metres==0 && !f.valid;
  Serial.printf("G1 isolated %s %.2f m %.2f km/h expired=%d\n",ok?"PASS":"FAIL",s.metres,s.speed*3.6,!f.valid);
}
static void benchFit(){
  if(!recorder.mounted() || SD.exists("/edge-test.fit") || SD.exists("/edge-test.rst")){
    Serial.println("SD test unavailable");return;
  }
  // Private test file only, never under /rides. Exercise the actual Recorder.
  auto mem=ps_malloc(sizeof(RideComputer));
  if(!mem)return;
  auto& rc=*new(mem) RideComputer();
  static Recorder tmp;
  rc.begin();rc.start();
  auto w=referenceRide();
  if(tmp.useMountedCard(recorder) && tmp.startRide(rc.state(),true)){
    rc.update({},NAN,NAN,1000,w.speed,w.metres,w.movingMs);
    tmp.tick(rc.state());
    bool restored=tmp.exerciseRecovery(rc);
    if(restored) {
      delay(10);
      rc.update({},NAN,NAN,1000,w.speed,w.metres,w.movingMs);
      tmp.tick(rc.state());
    }
    rc.stop();
    bool ok=tmp.stopRide(rc) && restored;
    File f=SD.open("/edge-test.fit",FILE_READ);
    uint8_t header[14]={};
    bool head=f && f.read(header,14)==14 && !memcmp(header+8,".FIT",4);
    uint32_t size=0;
    memcpy(&size,header+4,4);
    ok=ok && head && f.size()==size+16 && f.seek(0) && tmp.recordCount()==1;
    uint16_t crc=0;
    while(ok && f.available()){
      int b=f.read(); if(b<0){ok=false;break;}
      crc^=b;
      for(int i=0;i<8;i++)crc=(crc>>1)^((crc&1)?0xa001:0);
    }
    f.close();
    bool clean=SD.remove("/edge-test.fit");
    if(SD.exists("/edge-test.rst"))clean=SD.remove("/edge-test.rst") && clean;
    Serial.printf("TEST checkpoint reopen=%d records_after=%u ",restored,tmp.recordCount());
    Serial.printf("BENCH FIT %s bytes=%u crc=%u cleanup=%d\n",ok&&!crc?"PASS":"FAIL",size+16,crc,clean);
  }else Serial.println("test open failed");
  rc.~RideComputer();free(mem);
}
static void checkScreen() {
  testing = true;
  testStart = millis();
  lcd.fillScreen(0);
  line(0,0,2,"TL      UP ^          TR");
  lcd.fillRect(10,45,100,92,0xf800);
  lcd.fillRect(110,45,100,92,0x07e0);
  lcd.fillRect(210,45,100,92,0x001f);
  line(34,150,2,"RED     GREEN    BLUE");
  line(0,220,2,"BL                    BR");
  Serial.println("TOP ^ / RED GREEN BLUE / 6s");
}

#endif
static void toggleRide() {
  if (testing || demo || g_portal.running()) return;
  if (ride.state().recording) {
    ride.stop();
    lastResult=recorder.active()?(recorder.stopRide(ride)?"FIT 已保存":"FIT 写入失败"):"仅内存";
    Serial.println(lastResult);
    page=STATS;
    refreshHistory();
    recoverable=recorder.findCheckpoint(pending);
  } else {
    ride.reset();
    page=SPEED;lastResult="";
    ride.state().fix = liveFix();
    g_sensors.resetWheel();
    g_phone.cut();
    ride.start();
    Serial.println(recorder.startRide(ride.state()) ? "FIT started" : "RAM only");
    lastUpdate = millis();
  }
}

struct PageButton {
  bool raw=false, pressed=false;
  uint32_t changed=0, started=0;

  // Return the held duration once on release, or zero without an event.
  uint32_t poll(int pin, uint32_t now) {
    bool down = !digitalRead(pin);
    if (raw != down) { raw=down; changed=now; }
    if (pressed==raw || now-changed<40) return 0;
    pressed=raw;
    if (pressed) { started=now; return 0; }
    return now-started;
  }
};

void setup() {
  Serial.begin(115200);
  pinMode(BTN_NEXT_PIN,INPUT_PULLUP);
  pinMode(BTN_PREV_PIN,INPUT_PULLUP);
  pinMode(LCD_RST,OUTPUT);
  digitalWrite(LCD_RST,HIGH);
  delay(5);
  digitalWrite(LCD_RST,LOW);
  delay(50);
  digitalWrite(LCD_RST,HIGH);
  delay(50);
  lcd.init();
  lcd.setTextWrap(false);
  lcd.setRotation(rotation);
  lcd.fillScreen(0);
  ledcSetup(0,1000,10);
  ledcAttachPin(LCD_BL,0);
  Preferences prefs;
  if(prefs.begin("edgedisplay",true)){
    auto saved=prefs.getUShort("light",0);
    Backlight stored{uint8_t(saved>>6),bool(saved&32)};
    if(stored.valid())light=stored;
    prefs.end();
  }
  saveLight=xQueueCreate(1,sizeof(Backlight));
  if(saveLight)xTaskCreate(saveWorker,"backlight",4096,nullptr,1,nullptr);
  ledcWrite(0,light.duty());
  g_settings.load();
  ride.begin();
  canvas.setPsram(true);
  canvas.setColorDepth(16);
  screenOK=canvas.createSprite(320,240)!=nullptr;
  canvas.setTextWrap(false);
  if(!screenOK) line(8,60,2,"PSRAM error");
#if EDGE_ENGINEERING
  void* mem=ps_malloc(sizeof(Preview));
  if(mem)preview=new(mem) Preview();
#endif
  dashboard();
  g_portal.begin(&ride);
  g_phone.begin();
  g_sensors.begin();
  g_sensors.startScan(5);
  recorder.begin();
  uint32_t startMap=millis();
  gzStatus=loadGz();
  gzTime=millis()-startMap;
  g_phone.mapReady=gzBytes>0;
  reportGz();
  recoverable=recorder.findCheckpoint(pending);
  if(recoverable)page=HISTORY;
  refreshHistory();
  activity=millis();
#if EDGE_GPS
  gps.begin(Serial1,GPS_RX_PIN,GPS_TX_PIN,GPS_BAUD_TARGET);
#endif
  lastUpdate = millis();
}

void loop() {
#if EDGE_GPS
  gps.update();
#endif
  uint32_t now = millis();
  static PageButton nextButton, prevButton;
  uint32_t nextHeld=nextButton.poll(BTN_NEXT_PIN,now);
  uint32_t prevHeld=prevButton.poll(BTN_PREV_PIN,now);
  // Consume the whole wake gesture, including overlapping button presses.
  static bool waking=false;
  if(nextButton.pressed || prevButton.pressed){
    if(asleep){
      waking=true;
      asleep=false;
      ledcWrite(0,light.duty());
    }
    activity=now;
  }
  if(waking){
    nextHeld=prevHeld=0;
    if(!nextButton.pressed && !prevButton.pressed &&
       !nextButton.raw && !prevButton.raw) waking=false;
  }
  int cmd=Serial.read();
  g_portal.handle();
  if(g_portal.historyChanged){
    g_portal.historyChanged=false;historyOffset=0;refreshHistory();
    recoverable=recorder.findCheckpoint(pending);
  }
#if MULTI_SD
  if(!g_portal.running() && !demo && !testing){
    static uint32_t lastMapCheck=0;
    if(now-lastMapCheck>=200){
      lastMapCheck=now;
      const auto fix=g_phone.position().point;
      if(city::file || (fix.valid && now-fix.lastUpdateMs<15000))
        atlas::select(fix.lon,fix.lat,city::file!=nullptr,now,city::slot());
      else atlas::candidate=-1;
    }
    atlas::step(now);
    g_phone.mapReady=atlas::routeReady();
    g_phone.mapSlot=atlas::active<0?-1:atlas::regions[atlas::active].slot;
  }
#endif
  PhoneClock clockPacket;
  if(g_phone.takeClock(clockPacket)){
    uint32_t elapsed=millis()-clockPacket.received;
    if(elapsed<5000){
      uint32_t ms=clockPacket.ms+elapsed;
      timeval tv{time_t(clockPacket.utc+ms/1000),suseconds_t((ms%1000)*1000)};
      if(settimeofday(&tv,nullptr)==0){
        clockOffset=clockPacket.offset;
        clockFromPhone=true;
      }
    }
  }
  Backlight requested;
  if(g_phone.takeLight(requested))applyLight(requested,now);
  auto action=g_phone.takeCommand();
  if(action==PhoneCommand::Start && !ride.state().recording)cmd='s';
  if(action==PhoneCommand::Stop && ride.state().recording)cmd='s';
  if(action==PhoneCommand::Speed)cmd='0';
  if(action==PhoneCommand::Fix)cmd='3';
  if(action==PhoneCommand::Recall)cmd='Y';
#if EDGE_ENGINEERING
  if(action==PhoneCommand::Play)cmd='P';
#endif
  if(action==PhoneCommand::Overview)cmd='O';
  if(action==PhoneCommand::Follow)cmd='F';
  if(action==PhoneCommand::North)cmd='N';
  if(action==PhoneCommand::Heading)cmd='H';
  if(action==PhoneCommand::AutoZoom)cmd='A';
  if(action==PhoneCommand::CloseUp)cmd='C';
  if(action==PhoneCommand::Wide)cmd='W';
  if(action==PhoneCommand::Stats)cmd='1';
  if(action==PhoneCommand::History)cmd='4';
  if(action==PhoneCommand::DevicePage)cmd='5';
  if(action==PhoneCommand::LinkPage)cmd='6';
  if(action==PhoneCommand::Pause && ride.state().status==RideStatus::Running)cmd='p';
  if(action==PhoneCommand::Resume && ride.state().status==RideStatus::Paused)cmd='p';
  if(action==PhoneCommand::Track)cmd='2';
  if (nextHeld || prevHeld) {
    uint32_t held=nextHeld ? nextHeld : prevHeld;
    if(asleep)cmd=' ';
    else if(held<700 && popupShown){notice::dismiss();popupShown=false;}
    else if(!nextHeld)cmd=held<700?'<':'b';
    else if(held<700)cmd='n';
    else if(demo)cmd='m';
    else if(ride.state().recording)cmd=held>2000?'s':'p';
    else if(page==LINK)cmd='f';
    else if(page==DEVICE)cmd='b';
    else if(page==HISTORY)cmd=recoverable?'u':'h';
    else if(page==MAP && city::file)cmd=city::overview?'F':'O';
#if EDGE_ENGINEERING
    else if(page==MAP || page==FIX)cmd='m';
#else
    else if(page==MAP || page==FIX)cmd='0';
#endif
    else cmd='s';
  }
  if(cmd>=0){activity=now;asleep=false;ledcWrite(0,light.duty());}
  // w followed by exactly four digits, e.g. w2100 or w0900. Never wait for input.
  static int digits = -1, mm;
  if (digits >= 0 && cmd >= 0) {
    if (cmd < '0' || cmd > '9') {
      digits = -1;
      Serial.println("Use w2100");
    } else {
      mm = mm*10 + cmd-'0';
      if (++digits == 4) {
        digits = -1;
        if (mm >= 900 && mm <= 2500 && !ride.state().recording && !testing) {
          g_sensors.resetWheel(mm);
          g_settings.save();
          Serial.printf("Wheel %d mm\n",mm);
        } else Serial.println("Need idle, 0900..2500 mm");
      }
    }
    cmd = -1;
  }
  if(cmd=='V')Serial.println(EDGE_ENGINEERING ? "Engineering" : "EdgeESP 1.0 (18)");
  if (cmd == 'w' && !demo) { digits = 0; mm = 0; }
#if EDGE_ENGINEERING
  if(cmd=='?') Serial.println("0 speed 1 stats 2 route 3 GPS 4 history 5 device 6 WiFi; n next < previous g slideshow m demo s ride p pause l lap u recover h files b brightness v battery x unbind f AP j GPS-test k FIT-test t LCD+CSC r flip i info w2100");
#endif
#if !EDGE_ENGINEERING
  if(cmd=='?')Serial.println("EdgeESP 1.0 (18) | 0-6 pages, n next, < previous, s ride, p pause, l lap, u recover, h history, b light, v battery, x unbind, f WiFi, w2100 wheel, i status");
#endif
  bool active=ride.state().recording;
  static bool cycle=false;
  bool idle=!active && !testing && !demo && !g_portal.running();
  if(cmd=='T')reportGz();
  if(cmd=='T')Serial.printf("roads=%d bytes=%u rxMs=%u route=%u phone=%d fix=%d page=%d FIT=%d\n",streetmap::segments,g_phone.lastBytes,g_phone.lastDuration,g_phone.routeStamp,g_phone.connected(),phoneFix.valid,page,recorder.active());
  if(cmd=='D'){
    char diag[112];g_phone.diagnostics(diag,sizeof diag);
    Serial.printf("GPS,%u,%d,%d%s\n",millis(),g_phone.connected(),phoneFix.valid,diag);
  }
  if(cmd=='i') Serial.printf("CSC=%d SD=%d FIT=%d %.2fm %.2fkm/h uptime=%u page=%d demo=%d cycle=%d heap=%u psram=%u phone=%d fix=%d wheel=%d files=%d recovery=%d route=%u AP=%d clock=%d offset=%d light=%u auto=%d pwm=%u UTC=%lu\n",
      g_sensors.info(SLOT_CSC).connected, recorder.mounted(),recorder.active(),
      ride.state().distance,ride.state().speed*3.6,millis(),page,demo,cycle,ESP.getFreeHeap(),
      ESP.getFreePsram(),g_phone.connected(),phoneFix.valid,wheelSource,fileCount,recoverable,g_phone.routeStamp,g_portal.running(),clockFromPhone,clockOffset,light.pct,light.automatic,ledcRead(0),(unsigned long)time(nullptr));
  if(cmd=='i' || cmd=='v') Serial.printf("BAT mV=%u pct=%d charging=unknown\n",unsigned(cellMv),cellValid()?int(curvePct(cellMv)):-1);
  uint8_t* incoming=nullptr;
  if(g_phone.takeRoute(incoming)){
    if(demo || testing || g_portal.running())free(incoming);
    else {
      bool automatic=incoming && incoming[2]=='2' && (navrx::roadsEnd(incoming)[0]&1);
      bool wasOverview=city::overview;
      bool ok=city::install(incoming,idle);
      if(ok && automatic)city::overview=wasOverview;
      g_phone.routeStamp=ok?uint16_t(navrx::u32(city::file+8)%65534+1):0;
      if(ok && !automatic)cmd='2';
    }
  }
  if(cmd=='O'||cmd=='F')city::overview=cmd=='O';
  if(cmd=='N'||cmd=='H')city::northUp=cmd=='N';
  if(cmd=='A'||cmd=='C'||cmd=='W')city::zoom=cmd=='A'?0:cmd=='C'?1:2;
#if EDGE_ENGINEERING
  if(cmd=='s' && city::sampleOnly)city::stop();
  if(idle && (cmd=='J'||cmd=='P') && !city::out && city::sample()){
    city::playing=cmd=='P';
    g_phone.routeStamp=0;cmd='2';
  }
#endif
  if(idle && cmd=='Q' && city::file){
    city::stop();g_phone.routeStamp=0;
  }
  if(idle && cmd=='Y' && city::recall()){
    g_phone.routeStamp=uint16_t(navrx::u32(city::file+8)%65534+1);
    cmd='2';
  }
  if(idle)city::saveChunk();
#if EDGE_ENGINEERING
  static uint32_t nextPage;
  if(cmd=='g' && (idle||demo)) {
    cycle=!cycle;
    if(!demo)cmd='m';
    page=MAP;nextPage=now+9000;
  }else if(cmd=='n'||cmd=='<'||cmd=='m'||(cmd>='0'&&cmd<='6'))cycle=false;
  if(cmd=='m' && (idle||demo)){
    if(city::file){city::stop();g_phone.routeStamp=0;}
    if(demo){demo=false;g_course.clear();page=SPEED;}
    else if(preview && preview->begin(now)){demo=true;page=MAP;}
    Serial.printf("DEMO=%d\n",demo);
  }
  if(cycle && demo && int32_t(now-nextPage)>=0){
    page=(page+1)%4; nextPage=now+(page==MAP?9000:5000);
  }
#endif
  if(cmd=='n' || cmd=='<'){
    const int count=demo?4:int(PAGES);
    page=(page+(cmd=='n'?1:count-1))%count;
  }
  if(cmd>='0' && cmd<='6' && (!demo||cmd<='3'))page=cmd-'0';
  if(cmd=='b'){
    uint8_t pct=light.pct<25?25:light.pct<50?50:light.pct<100?100:10;
    applyLight({pct,light.automatic},now);
  }

  if(cmd=='v' && idle){page=DEVICE;}
  if(cmd=='x' && idle){g_sensors.unbindWheel();page=DEVICE;}
  if(cmd=='f' && (idle||g_portal.running())){g_portal.toggle();page=LINK;}
  if(cmd=='h' && idle){historyOffset=historyOffset+4<fileCount?historyOffset+4:0;refreshHistory();page=HISTORY;}
#if EDGE_ENGINEERING
  if(cmd=='j' && idle)benchPhone();
  if(cmd=='k' && idle && millis()>=1200)benchFit();
#endif
  if(cmd=='u' && idle && recoverable && recorder.resumeRide(pending)){
    ride.restore(pending.state,pending.profile);g_phone.cut();
    g_sensors.resetWheel();page=STATS;recoverable=false;lastResult="已恢复  p 继续";
    lastUpdate=millis();
  }
  if(cmd=='p' && active){
    if(ride.state().status==RideStatus::Paused){g_sensors.resetWheel();g_phone.cut();ride.resume();lastResult="";}
    else ride.pause();
  }
  if(cmd=='l' && ride.state().status==RideStatus::Running)ride.lap();
#if EDGE_ENGINEERING
  if(cmd=='z' && idle)activity=millis()-301000;
  if(cmd=='!' && !testing && !active && !g_portal.running() && screenOK){
    dashboard();
    Serial.println("FRAME565");
    Serial.write((const uint8_t*)canvas.getBuffer(),320*240*2);
    Serial.println("END565");
  }
#endif
#if EDGE_ENGINEERING
  if (cmd == 't' || cmd == 'r') {
    if (ride.state().recording) Serial.println("BUSY: stop ride first");
    else {
      if (cmd == 'r') { rotation ^= 2; lcd.setRotation(rotation); }
      checkScreen();
    }
  }
  if (testing && millis()-testStart >= 6000) {
    auto s = referenceRide();
    bool ok = fabs(s.metres-4.20)<0.001 && fabs(s.speed*3.6-15.12)<0.001;
    Serial.printf("CSC %s %.2f m %.2f km/h\n",ok?"PASS":"FAIL",s.metres,s.speed*3.6);
    testing = false;
    lcd.fillScreen(0);
  }
#endif
  now = millis();
  if (now-lastUpdate >= 200 || ((cmd=='s') && now!=lastUpdate)) {
    auto w = g_sensors.takeWheel(wheelSource);
    auto fallback=g_phone.sample(phoneFix,wheelSource);
    if(!wheelSource) w=fallback;
    static uint32_t lastSync=0;
    if(!clockFromPhone && phoneFix.timeValid && (lastSync==0 || now-lastSync>=60000)){
      timeval tv{time_t(phoneFix.unixTime),0};
      settimeofday(&tv,nullptr);
      lastSync=now;
    }
    if(!demo)city::update(phoneFix);
    const auto& rs=ride.state();
    snprintf(g_phone.details,sizeof g_phone.details,",%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d",
      int(rs.distance),int(rs.movingMs/1000),int(rs.speed*36+.5),int(rs.avgSpeed*36+.5),page,
      int(rs.status==RideStatus::Paused),int(clockFromPhone),int(recorder.mounted()),
      city::file?int(g_course.distanceRemaining()):-1,int(city::playing),int(city::overview),
      int(city::northUp),city::zoom,int(city::file && g_course.offCourse()),fileCount,int(bool(city::out)));
    g_phone.status(ride.state().recording,recorder.active(),phoneFix.valid,wheelSource,demo,light);
    ride.update(liveFix(),NAN,NAN,now-lastUpdate,w.speed,w.metres,w.movingMs);
    lastUpdate = now;
    FitSummary lap;
    if (ride.takeLapEvent(lap) && recorder.active()) recorder.markLap(lap);
    recorder.tick(ride.state());
    if(demo)preview->tick(now);
    { // GPIO9: 200k/200k divider. TP4054 CHRG is not routed to the MCU.
      uint32_t sum=0;
      for(int i=0;i<8;i++)sum+=analogReadMilliVolts(9);
      const uint32_t sample=(sum+2)/4;
      cellMv=cellValid() && sample>=3000 && sample<=4350 ? (3*cellMv+sample+2)/4 : sample;
    }
    if(demo || active || w.speed>0 || g_portal.running() || testing)activity=now;
    uint32_t silence=now-activity;
    asleep=light.automatic && silence>=300000;
    ledcWrite(0,light.duty(silence));
    if (!testing) dashboard();
  }
  if (cmd=='s') toggleRide();
  delay(5);
}
