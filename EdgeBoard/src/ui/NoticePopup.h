#pragma once
#include "link/Notice.h"
static bool popupShown,turnPriority;
static String noticeLine(const char* text,int width){
  canvas.setFont(&fonts::efontCN_16);
  canvas.setTextSize(1);
  String line=text;
  if(canvas.textWidth(line)<=width)return line;
  while(line.length() && canvas.textWidth(line)>width-24){
    unsigned i=line.length()-1;
    while(i && (uint8_t(line[i])&192)==128)--i;
    line.remove(i);
  }
  return line+"...";
}
static void popup(const char* wall){
  popupShown=false;
  notice::Item item;
  if(!notice::current(item))return;
  if(millis()-item.since>=(item.call?90000u:5000u)){
    notice::dismiss();
    return;
  }
  if(turnPriority)return;
  popupShown=true;
  if(item.call){
    canvas.fillScreen(BG);
    card(8,8,304,224);
    label(160,46,"来电",MINT,1,&fonts::efontCN_16,1.5);
    label(160,101,noticeLine(*item.title?item.title:"未知来电",184),WHITE,1,&fonts::efontCN_16,1.5);
    label(160,140,noticeLine(item.body,272),MUTED,1);
    label(160,202,"短按隐藏",MINT,1);
    return;
  }
  const char* name=!strcmp(item.app,"com.tencent.xin")?"微信":
                   !strcmp(item.app,"com.apple.MobileSMS")?"信息":
                   !strcmp(item.app,"com.apple.mobilephone")?"电话":"iPhone 通知";
  canvas.fillRect(0,0,320,80,BG);
  card(4,2,312,75);
  canvas.fillCircle(18,16,4,MINT);
  label(30,16,name,MINT);
  label(301,16,wall,MUTED,2);
  label(14,39,noticeLine(*item.title?item.title:"新通知",290),WHITE);
  label(14,61,noticeLine(item.body,290),MUTED);
  if(page==SPEED){
    canvas.fillRect(0,80,320,70,BG);
    const auto& stats=demo?preview->stats.state():ride.state();
    segment::draw(145,114,String(stats.speed*3.6,1),58,215);
    label(300,125,"km/h",MINT,2);
  }
}
