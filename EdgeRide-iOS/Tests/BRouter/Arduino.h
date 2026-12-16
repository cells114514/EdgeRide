#pragma once
#include <cstdint>
#include <cstdlib>
#include <cassert>
using QueueHandle_t=unsigned char**;
static auto ps_malloc=malloc;
constexpr bool pdTRUE=true;
inline bool xQueueSend(QueueHandle_t q,unsigned char** p,int){*q=*p;return true;}
