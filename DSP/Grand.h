#ifndef PIANOLOG_GRAND_H
#define PIANOLOG_GRAND_H
#include <stdint.h>

// One producer (Studio or the offline bounce) and one audio callback per piano.
typedef struct PLGrand PLGrand;
PLGrand *PLGrandCreate(const char *bankPath);
void PLGrandDestroy(PLGrand *piano);
void PLGrandSend(PLGrand *piano, uint8_t status, uint8_t a, uint8_t b);
void PLGrandStop(PLGrand *piano, int immediate);
void PLGrandRender(PLGrand *piano, float *left, float *right, uint32_t frames);
#endif
