#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
int ot_prepare_inference_privacy(void);
void *ot_ocr_load(const void *model, size_t size);
void ot_ocr_free(void *handle);
int ot_ocr_height(void *handle);
int ot_ocr_run(void *handle,const float *input,int width,int *ids,int capacity,int expected_classes);
#ifdef __cplusplus
}
#endif
