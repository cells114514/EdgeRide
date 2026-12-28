#include "RideFiles.h"
#include "link/WebPortal.h"
#include "config.h"
#include <WiFi.h>
#include <esp_wifi.h>
static bool parked;
#include <WebServer.h>

#include <SD.h>
#include <Preferences.h>

WebPortal g_portal;

static WebServer s_server(80);


#include <sys/time.h>
static const char kIndex[] PROGMEM = R"HTML(<!doctype html><html lang=zh><meta charset=utf-8>
<meta name=viewport content="width=device-width,initial-scale=1">
<title>EdgeESP · 骑行记录</title>
<style>body{margin:36px auto;padding:0 20px;background:#071521;color:#fff;font:16px system-ui;max-width:560px}small,a{color:#63efca}button,li{background:#133043;color:white;padding:14px;border-radius:12px;margin:8px 0;border:0}ul{list-style:none;padding:0}a{display:block}button{cursor:pointer}</style>
<small>EDGE ESP / USB + Wi-Fi</small><h1>骑行记录</h1>
<button id="sync">用本机时间校时</button> <span id="result"></span>
<h3>FIT / GPX 下载</h3><ul id="list"></ul>
<script>
document.querySelector('#sync').onclick=async()=>{
 const r=await fetch('/clock',{method:'POST',body:'utc='+Math.floor(Date.now()/1000),headers:{'Content-Type':'application/x-www-form-urlencoded'}});
 document.querySelector('#result').textContent=r.ok?'校时成功':'校时失败';
};
fetch('/api/files').then(r=>r.json()).then(rows=>{
 const list=document.querySelector('#list');
 if(!rows.length)list.textContent='暂无文件或未插卡';
 for(const f of rows){
 const a=document.createElement('a');a.textContent=f.n+'   '+Math.ceil(f.s/1024)+' KB';
 a.href='/dl?f='+encodeURIComponent(f.n);list.appendChild(document.createElement('li')).appendChild(a);
 }
});
</script></html>)HTML";
static bool allowed(const String& n) {
  if ((!n.endsWith(".fit") && !n.endsWith(".gpx")) || n.length()>40) return false;
  for (unsigned i=0;i<n.length()-4;i++)
    if (!isalnum((unsigned char)n[i]) && n[i]!='_' && n[i]!='-') return false;
  return true;
}
static void sendListing(const char* path) {
  String out = "[";
  File dir = SD.open(path);
  if (dir) {
    bool first = true;
    for (File f = dir.openNextFile(); f; f = dir.openNextFile()) {
      if (f.isDirectory()) continue;
      const char* n = f.name();
      const char* base = strrchr(n, '/');
      if (base) n = base + 1;
      if (!allowed(n) || out.length()>12000) continue;
      if (!first) out += ",";
      first = false;
      out += "{\"n\":\"";
      out += n;
      out += "\",\"s\":";
      out += String((uint32_t)f.size());
      out += "}";
    }
    dir.close();
  }
  out += "]";
  s_server.send(200, "application/json", out);
}

// Snapshot is limited to one hotspot session and consumed by a single POST.
static ridefiles::Entry* snapshot=nullptr;
static size_t entries=0;
static String ticket;
static void releaseSnapshot(){
  free(snapshot);snapshot=nullptr;entries=0;ticket="";
}
static void rideList(){
  releaseSnapshot();
  File dir=SD.open("/rides");
  if(!dir || !dir.isDirectory()){s_server.send(503,"text/plain","SD");return;}
  constexpr size_t limit=4096;
  snapshot=(ridefiles::Entry*)ps_malloc(limit*sizeof(*snapshot));
  if(!snapshot){s_server.send(503,"text/plain","memory");return;}
  for(File f=dir.openNextFile();f;f=dir.openNextFile()){
    if(f.isDirectory())continue;
    const char* n=f.name();
    const char* base=strrchr(n,'/');
    if(base)n=base+1;
    if(!ridefiles::recorded(n)||ridefiles::pending(SD,n))continue;
    if(entries==limit){
      releaseSnapshot();s_server.send(413,"text/plain","too many files");return;
    }
    strcpy(snapshot[entries].name,n);
    snapshot[entries++].size=f.size();
  }
  dir.close();
  char key[33];
  for(int i=0;i<4;i++)snprintf(key+i*8,9,"%08lx",(unsigned long)esp_random());
  ticket=key;
  s_server.sendHeader("Cache-Control","no-store");
  s_server.setContentLength(CONTENT_LENGTH_UNKNOWN);
  s_server.send(200,"application/json","");
  String chunk=String("{\"ticket\":\"")+ticket+"\",\"files\":[";
  for(size_t i=0;i<entries;i++){
    if(i)chunk+=",";
    chunk+=String("{\"n\":\"")+snapshot[i].name+"\",\"s\":"+String(snapshot[i].size)+"}";
    if(chunk.length()>1024){s_server.sendContent(chunk);chunk="";}
  }
  s_server.sendContent(chunk+"]}");
  s_server.sendContent("");
}

void WebPortal::routes() {
  const char* headers[]={"X-EdgeRide-Confirm"};
  s_server.collectHeaders(headers,1);
  s_server.on("/api/rides",HTTP_GET,rideList);
  s_server.on("/api/rides/clear",HTTP_POST,[this](){
    if(!_running || !_rc || _rc->state().recording || !snapshot || !ticket.length() ||
       s_server.header("X-EdgeRide-Confirm")!=ticket){
      s_server.send(409,"text/plain","refresh");return;
    }
    const size_t expected=entries;
    const size_t removed=ridefiles::erase(SD,snapshot,entries);
    releaseSnapshot();
    historyChanged=true;
    s_server.send(removed==expected?200:409,"text/plain",String(removed));
  });
  s_server.on("/", [](){s_server.send_P(200,"text/html",kIndex);});
  s_server.on("/api/files", [](){sendListing("/rides");});
  s_server.on("/clock",HTTP_POST,[](){
    long t=s_server.arg("utc").toInt();
    timeval tv{t,0};
    bool ok=t>1700000000 && !settimeofday(&tv,nullptr);
    s_server.send(ok?200:400,"text/plain",ok?"OK":"invalid");
  });
  s_server.on("/dl", [](){
    String name=s_server.arg("f");
    if(!allowed(name)){s_server.send(400,"text/plain","invalid");return;}
    String path="/rides/"+name;
    File f = SD.open(path, FILE_READ);
    if (!f) { s_server.send(404, "text/plain", "not found"); return; }
    s_server.sendHeader("Content-Disposition",
                        "attachment; filename=\"" + path.substring(path.lastIndexOf('/') + 1) + "\"");
    s_server.streamFile(f, "application/octet-stream");
    f.close();
  });

  s_server.onNotFound([]() { s_server.send(404, "text/plain", "404"); });
}

void WebPortal::begin(RideComputer* rc) {
  _rc = rc;

  routes();
}

void WebPortal::startServer() {
  // Eight digits including leading zeroes, renewed on each hotspot start.
  uint32_t code;
  do { code=esp_random(); } while(code>=4200000000UL);
  snprintf(password,sizeof password,"%08lu",(unsigned long)(code%100000000UL));
  WiFi.persistent(false);
  if (!WiFi.softAP(DEVICE_NAME,password)) { esp_wifi_stop(); parked=true; return; }
  if (parked && esp_wifi_start()!=ESP_OK) { Serial.println("AP start failed"); return; }
  parked=false;
  delay(80);
  Serial.printf("AP up %s\n",WiFi.softAPIP().toString().c_str());
  strlcpy(_ip,WiFi.softAPIP().toString().c_str(),sizeof _ip);
  // Wi-Fi and BLE share one radio; dropping TX power keeps coexistence sane.
  WiFi.setTxPower(WIFI_POWER_11dBm);
  s_server.begin();
  _running = true;
  _startedMs = millis();
}

void WebPortal::stop() {
  if (!_running) return;
  releaseSnapshot();
  s_server.stop();
  // Leave the driver allocated while NimBLE scans. Full deinit timed out
  // on this S3. Stop radio service and configure a fresh key before restart.
  if(esp_wifi_stop()!=ESP_OK) { Serial.println("AP stop failed"); return; }
  parked=true;
  Serial.println("AP stopped");
  _running = false;
  memset(password,0,sizeof password);
  _ip[0] = 0;
}

void WebPortal::toggle() { _running ? stop() : startServer(); }

void WebPortal::handle() {
  if (!_running) return;
  s_server.handleClient();
  // Nobody rides with Wi-Fi on for ten minutes by choice; assume they forgot.
  if (millis() - _startedMs > 600000UL) stop();
}
