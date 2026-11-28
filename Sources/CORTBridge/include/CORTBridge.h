#ifndef MD_ORT_BRIDGE_H
#define MD_ORT_BRIDGE_H
#include <stdint.h>
#include <stddef.h>
typedef struct MDRecognizer MDRecognizer;
typedef struct MDCancel MDCancel;
void md_wipe(void *bytes, size_t count);
MDCancel *md_cancel_create(void);
void md_cancel_set(MDCancel *cancel);
int md_cancelled(MDCancel *cancel);
void md_cancel_free(MDCancel *cancel);
MDRecognizer *md_create(const char *directory, int threads, char *error, size_t error_size);
void md_destroy(MDRecognizer *recognizer);
int md_transcribe(MDRecognizer *recognizer, float *samples, size_t count, MDCancel *cancel,
                  int32_t **tokens, size_t *token_count, char *error, size_t error_size);
void md_free_tokens(int32_t *tokens, size_t count);
const char *md_runtime_version(void);
#endif
