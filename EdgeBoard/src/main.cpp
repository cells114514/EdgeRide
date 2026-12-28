#include <driver/i2s.h>
#include <Arduino.h>
#include <LovyanGFX.hpp>
#include "config.h"
#include "Settings.h"
#include "sensors/BleSensors.h"
#include "ride/Recorder.h"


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
static uint32_t lastUpdate;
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

static void toggleRide() {
  if (g_portal.running()) return;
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
  if(!g_portal.running()){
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
    else if(ride.state().recording)cmd=held>2000?'s':'p';
    else if(page==LINK)cmd='f';
    else if(page==DEVICE)cmd='b';
    else if(page==HISTORY)cmd=recoverable?'u':'h';
    else if(page==MAP && city::file)cmd=city::overview?'F':'O';
    else if(page==MAP || page==FIX)cmd='0';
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
        if (mm >= 900 && mm <= 2500 && !ride.state().recording) {
          g_sensors.resetWheel(mm);
          g_settings.save();
          Serial.printf("Wheel %d mm\n",mm);
        } else Serial.println("Need idle, 0900..2500 mm");
      }
    }
    cmd = -1;
  }
  if(cmd=='V')Serial.println("EdgeRide " EDGE_RELEASE_LABEL);
  if (cmd == 'w') { digits = 0; mm = 0; }
  if(cmd=='?')Serial.println("EdgeRide " EDGE_RELEASE_LABEL " | 0-6 pages, n next, < previous, s ride, p pause, l lap, u recover, h history, b light, v battery, x unbind, f WiFi, w2100 wheel, i status");
  bool active=ride.state().recording;

  bool idle=!active && !g_portal.running();
  if(cmd=='i') Serial.printf("CSC=%d SD=%d FIT=%d %.2fm %.2fkm/h uptime=%u page=%d heap=%u psram=%u phone=%d fix=%d wheel=%d files=%d recovery=%d route=%u AP=%d clock=%d offset=%d light=%u auto=%d pwm=%u UTC=%lu\n",
      g_sensors.info(SLOT_CSC).connected, recorder.mounted(),recorder.active(),
      ride.state().distance,ride.state().speed*3.6,millis(),page,ESP.getFreeHeap(),
      ESP.getFreePsram(),g_phone.connected(),phoneFix.valid,wheelSource,fileCount,recoverable,g_phone.routeStamp,g_portal.running(),clockFromPhone,clockOffset,light.pct,light.automatic,ledcRead(0),(unsigned long)time(nullptr));
  if(cmd=='i' || cmd=='v') Serial.printf("BAT mV=%u pct=%d charging=unknown\n",unsigned(cellMv),cellValid()?int(curvePct(cellMv)):-1);
  uint8_t* incoming=nullptr;
  if(g_phone.takeRoute(incoming)){
    if(g_portal.running())free(incoming);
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
  if(idle && cmd=='Q' && city::file){
    city::stop();g_phone.routeStamp=0;
  }
  if(idle && cmd=='Y' && city::recall()){
    g_phone.routeStamp=uint16_t(navrx::u32(city::file+8)%65534+1);
    cmd='2';
  }
  if(idle)city::saveChunk();
  if(cmd=='n' || cmd=='<'){
    const int count=int(PAGES);
    page=(page+(cmd=='n'?1:count-1))%count;
  }
  if(cmd>='0' && cmd<='6')page=cmd-'0';
  if(cmd=='b'){
    uint8_t pct=light.pct<25?25:light.pct<50?50:light.pct<100?100:10;
    applyLight({pct,light.automatic},now);
  }

  if(cmd=='v' && idle){page=DEVICE;}
  if(cmd=='x' && idle){g_sensors.unbindWheel();page=DEVICE;}
  if(cmd=='f' && (idle||g_portal.running())){g_portal.toggle();page=LINK;}
  if(cmd=='h' && idle){historyOffset=historyOffset+4<fileCount?historyOffset+4:0;refreshHistory();page=HISTORY;}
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
    city::update(phoneFix);
    const auto& rs=ride.state();
    snprintf(g_phone.details,sizeof g_phone.details,",%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d",
      int(rs.distance),int(rs.movingMs/1000),int(rs.speed*36+.5),int(rs.avgSpeed*36+.5),page,
      int(rs.status==RideStatus::Paused),int(clockFromPhone),int(recorder.mounted()),
      city::file?int(g_course.distanceRemaining()):-1,0,int(city::overview),
      int(city::northUp),city::zoom,int(city::file && g_course.offCourse()),fileCount,int(bool(city::out)));
    g_phone.status(ride.state().recording,recorder.active(),phoneFix.valid,wheelSource,false,light);
    ride.update(liveFix(),NAN,NAN,now-lastUpdate,w.speed,w.metres,w.movingMs);
    lastUpdate = now;
    FitSummary lap;
    if (ride.takeLapEvent(lap) && recorder.active()) recorder.markLap(lap);
    recorder.tick(ride.state());
    { // GPIO9: 200k/200k divider. TP4054 CHRG is not routed to the MCU.
      uint32_t sum=0;
      for(int i=0;i<8;i++)sum+=analogReadMilliVolts(9);
      const uint32_t sample=(sum+2)/4;
      cellMv=cellValid() && sample>=3000 && sample<=4350 ? (3*cellMv+sample+2)/4 : sample;
    }
    if(active || w.speed>0 || g_portal.running())activity=now;
    uint32_t silence=now-activity;
    asleep=light.automatic && silence>=300000;
    ledcWrite(0,light.duty(silence));
    dashboard();
  }
  if (cmd=='s') toggleRide();
  delay(5);
}
