#pragma once
#include <Wire.h>
#include <driver/i2s.h>

// ES8311 playback only. Low volume, amp disabled between short cues.
static bool chirp() {
  static bool ready=false;
  if(!ready) {
    digitalWrite(1,HIGH); pinMode(1,OUTPUT);
    if(!Wire.begin(16,15,400000)) return false;
    Wire.beginTransmission(0x18);
    if(Wire.endTransmission()) return false;
    i2s_config_t cfg{};
    cfg.mode=i2s_mode_t(I2S_MODE_MASTER|I2S_MODE_TX);
    cfg.sample_rate=24000; cfg.bits_per_sample=I2S_BITS_PER_SAMPLE_16BIT;
    cfg.channel_format=I2S_CHANNEL_FMT_RIGHT_LEFT;
    cfg.communication_format=I2S_COMM_FORMAT_STAND_I2S;
    cfg.dma_buf_count=4; cfg.dma_buf_len=96; cfg.tx_desc_auto_clear=true;
    i2s_pin_config_t pins{};
    pins.mck_io_num=4; pins.bck_io_num=5; pins.ws_io_num=7;
    pins.data_out_num=8; pins.data_in_num=-1;
    if(i2s_driver_install(I2S_NUM_0,&cfg,0,nullptr)!=ESP_OK) return false;
    if(i2s_set_pin(I2S_NUM_0,&pins)!=ESP_OK) { i2s_driver_uninstall(I2S_NUM_0);return false; }
    const uint8_t seq[][2]={{0,31},{0,0},{0,128},{68,8},{1,48},{2,0},{3,16},{22,36},
      {4,16},{5,0},{11,0},{12,0},{16,31},{17,127},{19,16},{27,10},{28,106},{1,63},
      {6,3},{7,0},{8,255},{9,12},{10,76},{23,191},{14,2},{18,0},{20,26},{13,1},
      {21,64},{68,88},{49,0},{50,166},{55,8}};
    for(auto& r:seq) {
      Wire.beginTransmission(0x18); Wire.write(r,2);
      if(Wire.endTransmission()){i2s_driver_uninstall(I2S_NUM_0);return false;}
      if(!r[0]) delay(12);
    }
    ready=true;
  }
  i2s_start(I2S_NUM_0);
  i2s_zero_dma_buffer(I2S_NUM_0);
  digitalWrite(1,LOW);
  for(int j=0;j<20;j++) {
    int16_t buf[192];
    for(int i=0;i<96;i++) buf[2*i]=buf[2*i+1]=int(5200*sin(2*PI*i/24)*sin(PI*j/20));
    size_t n;
    if(i2s_write(I2S_NUM_0,buf,sizeof buf,&n,pdMS_TO_TICKS(30))!=ESP_OK) break;
  }
  delay(20); digitalWrite(1,HIGH); i2s_stop(I2S_NUM_0);
  return true;
}
