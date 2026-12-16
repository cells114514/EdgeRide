#pragma once
// Segments A..G are clockwise from the top, followed by the waist.
namespace segment {
constexpr uint8_t masks[]={0x3f,0x06,0x5b,0x4f,0x66,0x6d,0x7d,0x07,0x7f,0x6f};
static int pitch(char c,int h){
  if(c=='.'||c==':')return max(5,(h*23+50)/100);
  return (h*66+50)/100;
}
static int width(const String& text,int h){
  int n=0;
  for(size_t i=0;i<text.length();++i)n+=pitch(text[i],h);
  return n;
}
static void digit(int left,int top,int h,char ch,uint16_t color){
  int cell=pitch(ch,h),t=max(2,(h*12+50)/100);
  if(ch=='.'||ch==':'){
    int size=max(3,t),x=left+(cell-size)/2;
    if(ch=='.')canvas.fillRoundRect(x,top+h-size,size,size,size/4,color);
    else for(int i:{1,2})canvas.fillRect(x,top+h*i/3-size/2,size,size,color);
    return;
  }
  int w=cell-max(2,(h+5)/10),x=left+(cell-w)/2;
  int split=max(1,h/40),mid=(h-t)/2;
  uint8_t bits=ch=='-'?64:(ch>='0'&&ch<='9'?masks[ch-'0']:0);
  for(int b=0;b<7;b++){
    bool active=bits&(1<<b);
    if(!active && (h<34 || ch=='-'))continue;
    uint16_t ink=active?color:0x1125;
    bool horizontal=b==0 || b==3 || b==6;
    for(int i=0;i<t;i++){
      int bevel=abs(2*i+1-t)/2;
      if(horizontal){
        int inset=t/2+split+bevel;
        int y=b==0?0:b==3?h-t:mid;
        canvas.drawFastHLine(x+inset,top+y+i,w-2*inset,ink);
      }else{
        bool high=b==1 || b==5;
        int off=t/2+split+bevel;
        int y0=high?off:mid+off;
        int y1=high?mid+t-off:h-off;
        canvas.drawFastVLine(x+((b==1||b==2)?w-t:0)+i,top+y0,y1-y0,ink);
      }
    }
  }
}
static void draw(int x,int y,const String& text,int height,int limit,uint16_t color=WHITE,int align=1){
  int h=height;
  while(h>14 && width(text,h)>limit)--h;
  int start=x-width(text,h)*align/2;
  for(size_t i=0;i<text.length();++i){
    digit(start,y-h/2,h,text[i],color);
    start+=pitch(text[i],h);
  }
}
static void value(int x,int y,const String& text,const String& unit,int h,int limit,uint16_t color=WHITE,int align=1){
  canvas.setFont(&fonts::efontCN_16);canvas.setTextSize(1);
  int suffix=unit.length()?canvas.textWidth(unit)+5:0;
  while(h>14 && width(text,h)+suffix>limit)--h;
  int w=width(text,h),left=x-(w+suffix)*align/2;
  draw(left,y,text,h,limit-suffix,color,0);
  if(suffix)label(left+w+5,y,unit,color);
}
}
