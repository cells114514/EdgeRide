#include "link/RideFiles.h"
#include <cassert>
#include <map>
#include <string>
struct Mock {
  std::map<std::string,int> files;
  struct File {
    int length;
    explicit operator bool(){return length>=0;}
    bool isDirectory(){return false;}
    int size(){return length;}
    void close(){}
  };
  bool exists(const char* p){return files.count(p);}
  File open(const char* p,const char*){return File{exists(p)?files[p]:-1};}
  bool remove(const char* p){return files.erase(p);}
};
int main(){
  using namespace ridefiles;
  Mock fs;
  Entry list[]={{"20261229_010203.fit",25},{"20261229_010203.gpx",34},
                {"ride_003.fit",5},{"ride_003.gpx",7},{"ride_004.fit",2},
                {"../route.fit",4},{"backup.fit",5}};
  for(auto e:list)fs.files[std::string("/rides/")+e.name]=e.size;
  fs.files["/rides/ride_003.rst"]=12;
  fs.files["/rides/ride_004.fit"]=10;
  fs.files["/rides/ride_005.fit"]=30;
  fs.files["/maps/test.gzm"]=10;
  auto expected=fs.files;
  expected.erase("/rides/20261229_010203.fit");expected.erase("/rides/20261229_010203.gpx");
  assert(erase(fs,list,7)==2 && fs.files==expected);
  assert(erase(fs,list,7)==0 && fs.files==expected);
  puts("PASS snapshot, recovery pair, invalid name, changed size, added file, map, repeat");
}
