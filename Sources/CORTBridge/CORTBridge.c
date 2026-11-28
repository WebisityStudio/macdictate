#include "CORTBridge.h"
#include <onnxruntime_c_api.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <limits.h>

struct MDRecognizer { const OrtApi *api; OrtEnv *env; OrtMemoryInfo *memory; OrtSession *prep, *encoder, *decoder; };
struct MDCancel { atomic_bool value; const OrtApi *api; OrtRunOptions *options; };
void md_wipe(void *bytes, size_t count) { volatile unsigned char *p = (volatile unsigned char *)bytes; if (p) while (count--) *p++ = 0; }
MDCancel *md_cancel_create(void) {
    MDCancel *c = calloc(1, sizeof(MDCancel)); if (!c) return NULL;
    c->api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (c->api) { OrtStatus *s = c->api->CreateRunOptions(&c->options); if(s) c->api->ReleaseStatus(s); }
    return c;
}
void md_cancel_set(MDCancel *c) {
    if(c) {
        atomic_store(&c->value, true);
        if (c->options) { OrtStatus *s = c->api->RunOptionsSetTerminate(c->options); if(s) c->api->ReleaseStatus(s); }
    }
}
int md_cancelled(MDCancel *c) { return c && atomic_load(&c->value); }
void md_cancel_free(MDCancel *c) { if(c && c->options) c->api->ReleaseRunOptions(c->options); free(c); }
const char *md_runtime_version(void) { return OrtGetApiBase()->GetVersionString(); }
static int checked(const OrtApi *api, OrtStatus *status, char *error, size_t size) {
    if (!status) return 1;
    if (error && size) snprintf(error, size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status); return 0;
}
#define CHECK(x) do { if (!checked(api, (x), error, error_size)) goto fail; } while (0)
static OrtSession *session(MDRecognizer *r, const char *directory, const char *file, int threads, char *error, size_t error_size) {
    const OrtApi *api = r->api; OrtSessionOptions *options = NULL; OrtSession *result = NULL;
    char path[PATH_MAX];
    if (snprintf(path, sizeof(path), "%s/%s", directory, file) >= sizeof(path)) return NULL;
    CHECK(api->CreateSessionOptions(&options));
    CHECK(api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL));
    CHECK(api->SetSessionExecutionMode(options, ORT_SEQUENTIAL));
    CHECK(api->SetInterOpNumThreads(options, 1));
    CHECK(api->SetIntraOpNumThreads(options, threads));
    CHECK(api->SetSessionLogSeverityLevel(options, ORT_LOGGING_LEVEL_ERROR));
    CHECK(api->CreateSession(r->env, path, options, &result));
fail:
    if (options) api->ReleaseSessionOptions(options);
    return result;
}
MDRecognizer *md_create(const char *directory, int threads, char *error, size_t error_size) {
    const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api || strcmp(md_runtime_version(), "1.32.0")) { snprintf(error, error_size, "ONNX Runtime 1.32.0 is required"); return NULL; }
    MDRecognizer *r = calloc(1, sizeof(*r)); if (!r) return NULL; r->api = api;
    CHECK(api->CreateEnv(ORT_LOGGING_LEVEL_FATAL, "MacDictate", &r->env));
    CHECK(api->DisableTelemetryEvents(r->env));
    CHECK(api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &r->memory));
    r->prep = session(r, directory, "nemo128.onnx", threads < 2 ? threads : 2, error, error_size);
    if (!r->prep) goto fail;
    r->encoder = session(r, directory, "encoder-model.int8.onnx", threads, error, error_size);
    if (!r->encoder) goto fail;
    r->decoder = session(r, directory, "decoder_joint-model.int8.onnx", 1, error, error_size);
    if (!r->decoder) goto fail;
    return r;
fail:
    md_destroy(r); return NULL;
}
void md_destroy(MDRecognizer *r) {
    if (!r) return;
    const OrtApi *a = r->api;
    if (r->decoder) a->ReleaseSession(r->decoder);
    if (r->encoder) a->ReleaseSession(r->encoder);
    if (r->prep) a->ReleaseSession(r->prep);
    if (r->memory) a->ReleaseMemoryInfo(r->memory);
    if (r->env) a->ReleaseEnv(r->env);
    free(r);
}
static void release_private(const OrtApi *api, OrtValue *value) {
    if (!value) return;
    OrtTensorTypeAndShapeInfo *shape = NULL; void *data = NULL; size_t count = 0;
    ONNXTensorElementDataType type = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
    OrtStatus *s = api->GetTensorTypeAndShape(value, &shape);
    if (!s) {
        s = api->GetTensorShapeElementCount(shape, &count); if (s) { api->ReleaseStatus(s); count = 0; }
        s = api->GetTensorElementType(shape, &type); if (s) { api->ReleaseStatus(s); count = 0; }
        s = api->GetTensorMutableData(value, &data); if (s) { api->ReleaseStatus(s); count = 0; }
        if (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) md_wipe(data, count * sizeof(float));
        api->ReleaseTensorTypeAndShapeInfo(shape);
    } else api->ReleaseStatus(s);
    api->ReleaseValue(value);
}
static int argmax(const float *values, int count) {
    int best = 0; for (int i=1; i<count; i++) if(values[i] > values[best]) best = i; return best;
}
int md_transcribe(MDRecognizer *r, float *samples, size_t count, MDCancel *cancel,
                  int32_t **tokens, size_t *token_count, char *error, size_t error_size) {
    const OrtApi *api = r->api; int success = 0;
    OrtValue *prep_in[2] = {0}, *prep_out[2] = {0}, *enc_out[2] = {0}, *dec_in[5] = {0}, *dec_out[3] = {0};
    OrtTensorTypeAndShapeInfo *shape = NULL;
    float state1[1280] = {0}, state2[1280] = {0}, frame[1024] = {0};
    int32_t target = 1024, target_length = 1;
    int64_t n = (int64_t)count, wave_dims[] = {1, n}, one[] = {1}, frame_dims[] = {1,1024,1}, target_dims[] = {1,1}, state_dims[] = {2,1,640};
    *tokens = NULL; *token_count = 0; size_t capacity = 256;
    int32_t *ids = malloc(capacity * sizeof(int32_t)); if (!ids) goto fail;
    if (md_cancelled(cancel)) goto fail;
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, samples, count*sizeof(float), wave_dims, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &prep_in[0]));
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, &n, sizeof(n), one, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &prep_in[1]));
    const char *prep_names[] = {"waveforms", "waveforms_lens"}, *prep_outputs[] = {"features", "features_lens"};
    CHECK(api->Run(r->prep, cancel ? cancel->options : NULL, prep_names, (const OrtValue * const *)prep_in, 2, prep_outputs, 2, prep_out));
    if (md_cancelled(cancel)) goto fail;
    const char *enc_names[] = {"audio_signal", "length"}, *enc_outputs[] = {"outputs", "encoded_lengths"};
    CHECK(api->Run(r->encoder, cancel ? cancel->options : NULL, enc_names, (const OrtValue * const *)prep_out, 2, enc_outputs, 2, enc_out));
    if (md_cancelled(cancel)) goto fail;
    CHECK(api->GetTensorTypeAndShape(enc_out[0], &shape));
    size_t dims_count = 0; CHECK(api->GetDimensionsCount(shape, &dims_count));
    if(dims_count != 3) goto fail;
    int64_t dims[3]; CHECK(api->GetDimensions(shape, dims, 3));
    api->ReleaseTensorTypeAndShapeInfo(shape); shape = NULL;
    if(dims[0] != 1 || dims[1] != 1024 || dims[2] <= 0 || dims[2] > INT_MAX) goto fail;
    float *encoded = NULL; int64_t *length = NULL;
    CHECK(api->GetTensorMutableData(enc_out[0], (void **)&encoded));
    CHECK(api->GetTensorMutableData(enc_out[1], (void **)&length));
    int enc_time = (int)dims[2], encoded_length = (int)(*length < enc_time ? *length : enc_time);
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, frame, sizeof(frame), frame_dims, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &dec_in[0]));
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, &target, sizeof(target), target_dims, 2, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32, &dec_in[1]));
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, &target_length, sizeof(target_length), one, 1, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32, &dec_in[2]));
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, state1, sizeof(state1), state_dims, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &dec_in[3]));
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, state2, sizeof(state2), state_dims, 3, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &dec_in[4]));
    const char *dec_names[] = {"encoder_outputs", "targets", "target_length", "input_states_1", "input_states_2"};
    const char *dec_outputs[] = {"outputs", "output_states_1", "output_states_2"};
    int t = 0, emitted_at_frame = 0;
    while (t < encoded_length) {
        if (md_cancelled(cancel)) goto fail;
        for (int d=0; d<1024; d++) frame[d] = encoded[d * enc_time + t];
        CHECK(api->Run(r->decoder, cancel ? cancel->options : NULL, dec_names, (const OrtValue * const *)dec_in, 5, dec_outputs, 3, dec_out));
        CHECK(api->GetTensorTypeAndShape(dec_out[0], &shape));
        size_t logits_count = 0; CHECK(api->GetTensorShapeElementCount(shape, &logits_count));
        api->ReleaseTensorTypeAndShapeInfo(shape); shape = NULL;
        if (logits_count != 1030) goto fail;
        float *logits = NULL; CHECK(api->GetTensorMutableData(dec_out[0], (void **)&logits));
        int token = argmax(logits, 1025), step = argmax(logits + 1025, 5);
        if (token != 1024) {
            float *s1 = NULL, *s2 = NULL;
            CHECK(api->GetTensorMutableData(dec_out[1], (void **)&s1));
            CHECK(api->GetTensorMutableData(dec_out[2], (void **)&s2));
            memcpy(state1, s1, sizeof(state1)); memcpy(state2, s2, sizeof(state2));
            target = token;
            if (*token_count == capacity) { capacity *= 2; int32_t *grown = realloc(ids, capacity * sizeof(int32_t)); if(!grown) goto fail; ids = grown; }
            ids[(*token_count)++] = token; emitted_at_frame++;
        }
        if(step > 0) { t += step; emitted_at_frame = 0; }
        else if(token == 1024 || emitted_at_frame >= 10) { t++; emitted_at_frame = 0; }
        for (int i=0; i<3; i++) { release_private(api, dec_out[i]); dec_out[i] = NULL; }
    }
    *tokens = ids; ids = NULL; success = 1;
fail:
    if(shape) api->ReleaseTensorTypeAndShapeInfo(shape);
    for(int i=0;i<2;i++) { if(prep_in[i]) api->ReleaseValue(prep_in[i]); release_private(api, prep_out[i]); release_private(api, enc_out[i]); }
    for(int i=0;i<5;i++) if(dec_in[i]) api->ReleaseValue(dec_in[i]);
    for(int i=0;i<3;i++) release_private(api, dec_out[i]);
    md_wipe(state1, sizeof(state1)); md_wipe(state2, sizeof(state2)); md_wipe(frame, sizeof(frame));
    if(ids) { md_wipe(ids, capacity * sizeof(int32_t)); free(ids); }
    if(!success) *token_count = 0;
    return success;
}
void md_free_tokens(int32_t *tokens, size_t count) { md_wipe(tokens, count * sizeof(int32_t)); free(tokens); }
