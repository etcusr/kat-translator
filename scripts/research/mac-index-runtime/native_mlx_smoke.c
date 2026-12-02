/*
 * Headless integration smoke for the unchanged shipping C/Python MLX bridge.
 * This is not an app UI, Swift routing, IPC, sandbox, or packaging test.
 * Run only on the explicitly selected Apple M1 Max, with isolated resources.
 *
 * Usage: native_mlx_smoke RESOURCES MODEL RUNTIME EXPECTED_MLX RECEIPT
 * Build: see the experiment's native-bridge/build-manifest.json.
 */
#include <Python.h>
#include "MLXRuntime.h"
#include <mach-o/dyld.h>
#include <sys/sysctl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <limits.h>
#include <math.h>
#include <time.h>
#include <unistd.h>

#define CAPACITY 65536
#define MAX_CASES 16
#define MAX_IMAGES 32

static const char *en_prefix =
    "<|im_start|>user\n请将以下文本翻译为英语，直接输出翻译结果，不要进行任何解释。\n\n";
static const char *ru_prefix =
    "<|im_start|>user\n请将以下文本翻译为俄语，直接输出翻译结果，不要进行任何解释。\n\n";
static const char *suffix =
    "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
static const char *ru_text =
    "В этом синтетическом тесте библиотека откроется 18 октября. Можно ли вернуть книгу?";
static const char *en_text =
    "The library will reopen on October 18. Please return the book before six in the evening.";
static const char *cancel_text =
    "В понедельник библиотека откроется в девять часов утра. Посетители смогут вернуть книги "
    "у главной стойки и получить новые читательские билеты. Во вторник сотрудник проведёт "
    "экскурсию по обновлённому залу. Пожалуйста, сохраните номер заявки и приходите за десять "
    "минут до начала. Если встречу перенесут, сообщение появится на информационном стенде. "
    "В среду небольшая группа обсудит книги о морских путешествиях и истории города.";

typedef struct {
    const char *name;
    int code, count, expected_code, pass;
    int cancel_on_first;
    atomic_int calls, closed, late;
    int calls_at_return;
    int partials_are_prefixes;
    void *flag;
    double start, elapsed, first, first_partial, cancel_at, cancel_seconds;
    char output[CAPACITY], first_text[CAPACITY], last_text[CAPACITY];
} Case;

typedef struct { void *flag; double start, cancelled_at; } Timer;

static Case cases[MAX_CASES];
static int case_count, failed;
static char image_paths[MAX_IMAGES][PATH_MAX];
static int image_count, image_overflow, runtime_images_ok;
static char expected_runtime[PATH_MAX], expected_worker[PATH_MAX];
static char *runtime_json;
static int runtime_metadata_ok;
static double load_seconds, total_start;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}
static void sleep_ms(long ms) {
    struct timespec t = {ms / 1000, (ms % 1000) * 1000000};
    while (nanosleep(&t, &t) != 0) {}
}
static int under(const char *path, const char *root) {
    size_t n = strlen(root);
    return strncmp(path, root, n) == 0 && (path[n] == '/' || path[n] == 0);
}
static void json_string(FILE *out, const char *text) {
    fputc('"', out);
    for (const unsigned char *p = (const unsigned char *)(text ? text : ""); *p; p++) {
        switch (*p) {
            case '"': fputs("\\\"", out); break;
            case '\\': fputs("\\\\", out); break;
            case '\n': fputs("\\n", out); break;
            case '\r': fputs("\\r", out); break;
            case '\t': fputs("\\t", out); break;
            default:
                if (*p < 0x20) fprintf(out, "\\u%04x", *p);
                else fputc(*p, out);
        }
    }
    fputc('"', out);
}
static void partial(const char *text, void *user) {
    Case *c = user;
    if (atomic_load(&c->closed)) {
        atomic_fetch_add(&c->late, 1);
        return;
    }
    int count = atomic_fetch_add(&c->calls, 1) + 1;
    if (!text || !*text || strlen(text) >= CAPACITY) {
        c->partials_are_prefixes = 0;
        return;
    }
    if (count == 1) {
        c->first_partial = now() - c->start;
        strcpy(c->first_text, text);
    }
    size_t previous = strlen(c->last_text);
    if (strncmp(text, c->last_text, previous) != 0) c->partials_are_prefixes = 0;
    strcpy(c->last_text, text);
    if (c->cancel_on_first && count == 1) {
        c->cancel_at = now();
        kat_mlx_flag_cancel(c->flag);
    }
}
static void *cancel_timer(void *ptr) {
    Timer *t = ptr;
    sleep_ms(50);
    t->cancelled_at = now();
    kat_mlx_flag_cancel(t->flag);
    return NULL;
}
static Case *run_case(void *engine, const char *name, const char *prefix,
                      const char *text, size_t capacity, int expected,
                      int stream, int pre_cancel, int partial_cancel, int timed_cancel) {
    Case *c = &cases[case_count++];
    memset(c, 0, sizeof(*c));
    c->name = name; c->expected_code = expected; c->first = -1;
    c->first_partial = -1; c->cancel_seconds = -1;
    c->partials_are_prefixes = 1; c->cancel_on_first = partial_cancel;
    atomic_init(&c->calls, 0); atomic_init(&c->closed, 0); atomic_init(&c->late, 0);
    c->count = kat_mlx_count(engine, prefix, text, suffix);
    c->flag = kat_mlx_flag_create();
    if (!c->flag) { c->code = -99; c->pass = 0; failed = 1; return c; }
    if (pre_cancel) kat_mlx_flag_cancel(c->flag);
    fprintf(stderr, "NATIVE_CASE_BEGIN %s\n", name); fflush(stderr);
    Timer timer = { .flag = c->flag };
    pthread_t thread;
    int thread_started = 0;
    c->start = now(); timer.start = c->start;
    if (timed_cancel) {
        if (pthread_create(&thread, NULL, cancel_timer, &timer) != 0) {
            c->code = -98; c->pass = 0; failed = 1;
            kat_mlx_flag_free(c->flag); c->flag = NULL; return c;
        }
        thread_started = 1;
    }
    c->code = stream
        ? kat_mlx_run_stream(engine, prefix, text, suffix, c->flag,
                             c->output, capacity, &c->first, partial, c)
        : kat_mlx_run(engine, prefix, text, suffix, c->flag,
                      c->output, capacity, &c->first);
    double returned = now();
    c->elapsed = returned - c->start;
    atomic_store(&c->closed, 1);
    c->calls_at_return = atomic_load(&c->calls);
    if (thread_started) {
        pthread_join(thread, NULL);
        c->cancel_at = timer.cancelled_at;
    }
    if (c->cancel_at > 0) c->cancel_seconds = returned - c->cancel_at;
    kat_mlx_flag_free(c->flag); c->flag = NULL;
    sleep_ms(50);
    c->pass = c->code == expected && atomic_load(&c->late) == 0;
    if (expected == 0) {
        c->pass &= *c->output != 0 && isfinite(c->first) && c->first >= 0 && c->first <= c->elapsed;
        if (stream) {
            c->pass &= c->calls_at_return > 0 && c->partials_are_prefixes;
            c->pass &= strncmp(c->output, c->last_text, strlen(c->last_text)) == 0;
            c->pass &= c->first_partial >= 0 && c->first_partial < c->elapsed;
            /* Prove a useful callback existed before the complete output. */
            c->pass &= strlen(c->first_text) < strlen(c->output);
        }
    } else {
        c->pass &= *c->output == 0 && c->first == -1;
    }
    if (partial_cancel) c->pass &= c->calls_at_return == 1 && c->cancel_seconds >= 0;
    if (timed_cancel) c->pass &= c->cancel_at > c->start && c->cancel_seconds >= 0;
    if (pre_cancel || strcmp(name, "input_limit") == 0) c->pass &= c->calls_at_return == 0;
    if (!c->pass) failed = 1;
    fprintf(stderr, "NATIVE_CASE_END %s code=%d pass=%d partials=%d seconds=%.6f\n",
            name, c->code, c->pass, c->calls_at_return, c->elapsed); fflush(stderr);
    return c;
}
static int capture_runtime(const char *expected_version) {
    PyGILState_STATE gil = PyGILState_Ensure();
    const char *script =
        "import json as _j, sys as _s, os as _o\n"
        "import mlx.core as _m, index_mlx as _i\n"
        "from omlx.custom_kernels.qwen35_prefill import fast as _p\n"
        "from omlx.custom_kernels.decode_fast import fast as _d\n"
        "_kat_native_meta = dict(mlx_version=_m.__version__, "
        "worker_file=_o.path.realpath(_i.__file__), core_file=_o.path.realpath(_m.__file__), "
        "sys_path=list(_s.path), python_version=_s.version, isolated=bool(_s.flags.isolated), "
        "ignore_environment=bool(_s.flags.ignore_environment), no_user_site=bool(_s.flags.no_user_site), "
        "write_bytecode=not _s.dont_write_bytecode, "
        "native_prefill=_p._ext is not None, native_decode=_d._ext is not None, "
        "prefill_file=_o.path.realpath(_p._ext.__file__) if _p._ext else None, "
        "decode_file=_o.path.realpath(_d._ext.__file__) if _d._ext else None)\n"
        "_kat_native_json = _j.dumps(_kat_native_meta, ensure_ascii=False)\n";
    int ok = PyRun_SimpleString(script) == 0;
    PyObject *main = PyImport_AddModule("__main__");
    PyObject *dict = main ? PyModule_GetDict(main) : NULL;
    PyObject *meta = dict ? PyDict_GetItemString(dict, "_kat_native_meta") : NULL;
    PyObject *j = dict ? PyDict_GetItemString(dict, "_kat_native_json") : NULL;
    const char *encoded = j ? PyUnicode_AsUTF8(j) : NULL;
    if (encoded) runtime_json = strdup(encoded); else ok = 0;
    if (meta) {
        const char *version = PyUnicode_AsUTF8(PyDict_GetItemString(meta, "mlx_version"));
        const char *core = PyUnicode_AsUTF8(PyDict_GetItemString(meta, "core_file"));
        const char *worker = PyUnicode_AsUTF8(PyDict_GetItemString(meta, "worker_file"));
        const char *prefill = PyUnicode_AsUTF8(PyDict_GetItemString(meta, "prefill_file"));
        const char *decode = PyUnicode_AsUTF8(PyDict_GetItemString(meta, "decode_file"));
        ok &= version && strcmp(version, expected_version) == 0;
        ok &= core && under(core, expected_runtime);
        ok &= prefill && under(prefill, expected_runtime);
        ok &= decode && under(decode, expected_runtime);
        ok &= worker && strcmp(worker, expected_worker) == 0;
        for (const char **key = (const char *[]){"isolated","ignore_environment","no_user_site","native_prefill","native_decode",NULL}; *key; key++)
            ok &= PyObject_IsTrue(PyDict_GetItemString(meta, *key)) == 1;
        ok &= PyObject_IsTrue(PyDict_GetItemString(meta, "write_bytecode")) == 0;
    } else ok = 0;
    if (PyErr_Occurred()) { PyErr_PrintEx(0); ok = 0; }
    PyGILState_Release(gil);
    return ok;
}
static int capture_images(void) {
    int found_libmlx = 0, found_prefill = 0, found_decode = 0, ok = 1;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || (!strstr(path, "/mlx/") && !strstr(path, "/omlx/"))) continue;
        char resolved[PATH_MAX];
        if (!realpath(path, resolved)) { ok = 0; continue; }
        ok &= under(resolved, expected_runtime);
        if (strstr(resolved, "/libmlx.dylib")) found_libmlx++;
        if (strstr(resolved, "libomlx_qwen35_prefill_kernel_ops.dylib")) found_prefill++;
        if (strstr(resolved, "libomlx_decode_fast_kernel_ops.dylib")) found_decode++;
        if (image_count < MAX_IMAGES) snprintf(image_paths[image_count++], PATH_MAX, "%s", resolved);
        else image_overflow = 1;
    }
    return ok && !image_overflow && found_libmlx == 1 && found_prefill == 1 && found_decode == 1;
}
static int write_receipt(const char *path, const char *hardware, uint64_t memory,
                         const char *resources, const char *model, const char *version,
                         int loaded, int glossary_clear_ok, int count_ok, int no_late) {
    FILE *out = fopen(path, "wx");
    if (!out) { perror("receipt"); return 0; }
    fputs("{\n\"schema_version\":1,\"test_kind\":\"headless_production_native_bridge\","
          "\"full_app_ui_tested\":false,\"swift_routing_tested\":false,\"ipc_tested\":false,"
          "\"hardware\":", out); json_string(out, hardware);
    fprintf(out, ",\"memory_bytes\":%llu,\"pid\":%d,\"resources\":",
            (unsigned long long)memory, getpid()); json_string(out, resources);
    fputs(",\"model\":", out); json_string(out, model);
    fputs(",\"expected_runtime\":", out); json_string(out, expected_runtime);
    fputs(",\"expected_mlx_version\":", out); json_string(out, version);
    fprintf(out, ",\"loaded\":%s,\"load_seconds\":%.9f,\"glossary_clear_ok\":%s,"
                 "\"count_bounds_ok\":%s,\"no_late_callbacks\":%s,"
                 "\"late_callback_observation_seconds_after_each_call\":0.05,"
                 "\"runtime_metadata_ok\":%s,\"runtime_images_ok\":%s,"
                 "\"runtime\":%s,\"loaded_images\":[",
            loaded ? "true":"false", load_seconds, glossary_clear_ok ? "true":"false",
            count_ok ? "true":"false", no_late ? "true":"false",
            runtime_metadata_ok ? "true":"false", runtime_images_ok ? "true":"false",
            runtime_json ? runtime_json:"null");
    for (int i=0;i<image_count;i++) { if(i) fputc(',',out); json_string(out,image_paths[i]); }
    fputs("],\"cases\":[", out);
    for (int i=0;i<case_count;i++) {
        Case *c = &cases[i];
        if (i) fputc(',',out);
        char first_json[64];
        if (isfinite(c->first)) snprintf(first_json, sizeof(first_json), "%.9f", c->first);
        else strcpy(first_json, "null");
        fputs("{\"name\":",out); json_string(out,c->name);
        fprintf(out,",\"code\":%d,\"expected_code\":%d,\"passed\":%s,\"prompt_tokens\":%d,"
                    "\"seconds\":%.9f,\"first_token_seconds\":%s,\"partial_count\":%d,"
                    "\"late_callback_count\":%d,\"first_partial_seconds\":%.9f,"
                    "\"cancel_to_return_seconds\":%.9f,\"output\":",
                c->code,c->expected_code,c->pass?"true":"false",c->count,
                c->elapsed,first_json,c->calls_at_return,atomic_load(&c->late),
                c->first_partial,c->cancel_seconds);
        json_string(out,c->output);
        fputs(",\"first_partial\":",out);json_string(out,c->first_text);
        fputc('}',out);
    }
    fprintf(out,"],\"total_seconds\":%.9f,\"status\":\"%s\"}\n",
            now()-total_start,failed?"failed":"passed");
    int ok = fflush(out) == 0;
    ok &= fsync(fileno(out)) == 0;
    ok &= fclose(out) == 0;
    return ok;
}
int main(int argc, char **argv) {
    if (argc != 6) {
        fprintf(stderr,"Usage: %s RESOURCES MODEL RUNTIME EXPECTED_MLX RECEIPT\n",argv[0]);
        return 64;
    }
    char hardware[256] = ""; size_t size=sizeof(hardware);
    uint64_t memory=0; size_t memory_size=sizeof(memory);
    if (sysctlbyname("machdep.cpu.brand_string",hardware,&size,NULL,0) != 0 ||
        strcmp(hardware,"Apple M1 Max") != 0 ||
        sysctlbyname("hw.memsize",&memory,&memory_size,NULL,0) != 0 ||
        memory != 68719476736ULL) {
        fprintf(stderr,"M1 Max 64 GiB guard failed: %s\n",hardware); return 65;
    }
    if (!realpath(argv[3],expected_runtime)) { perror("runtime"); return 66; }
    char worker_candidate[PATH_MAX];
    if (snprintf(worker_candidate, sizeof(worker_candidate), "%s/IndexPython/index_mlx.py", argv[1]) >= (int)sizeof(worker_candidate) ||
        !realpath(worker_candidate, expected_worker)) { perror("worker"); return 66; }
    if (access(argv[5],F_OK) == 0) { fprintf(stderr,"Refusing to replace receipt\n"); return 67; }
    setenv("HF_HUB_OFFLINE","1",1);
    setenv("TRANSFORMERS_OFFLINE","1",1);
    setenv("HF_HUB_DISABLE_TELEMETRY","1",1);
    total_start=now();
    double began=now();
    void *engine=kat_mlx_load(argv[1],argv[2]);
    load_seconds=now()-began;
    int glossary_clear_ok=0, count_ok=0, no_late=1;
    if (!engine) { failed=1; goto finish; }
    runtime_metadata_ok=capture_runtime(argv[4]);
    runtime_images_ok=capture_images();
    if (!runtime_metadata_ok || !runtime_images_ok) {
        failed=1; fprintf(stderr,"Runtime identity/isolation check failed\n"); goto close_engine;
    }
    void *flag=kat_mlx_flag_create();
    glossary_clear_ok=flag && kat_mlx_prepare_glossary(engine,"","",flag)==0;
    if(flag)kat_mlx_flag_free(flag);
    if(!glossary_clear_ok) { failed=1; goto close_engine; }
    char *long_text=calloc(5001,8);
    if(!long_text) { failed=1; goto close_engine; }
    for(int i=0;i<5000;i++)strcat(long_text,"word ");
    int ordinary_count=kat_mlx_count(engine,en_prefix,ru_text,suffix);
    int large_count=kat_mlx_count(engine,en_prefix,long_text,suffix);
    count_ok=ordinary_count>0 && ordinary_count<=1536 && large_count>1536;
    if(!count_ok)failed=1;
    run_case(engine,"pre_cancel",en_prefix,ru_text,CAPACITY,2,1,1,0,0);
    run_case(engine,"input_limit",en_prefix,long_text,CAPACITY,1,1,0,0,0);
    free(long_text);
    run_case(engine,"output_limit",en_prefix,ru_text,2,1,0,0,0,0);
    Case *reference=run_case(engine,"ru_en_stream",en_prefix,ru_text,CAPACITY,0,1,0,0,0);
    run_case(engine,"first_partial_cancel",en_prefix,cancel_text,CAPACITY,2,1,0,1,0);
    Case *reuse=run_case(engine,"reuse_after_partial_cancel",en_prefix,ru_text,CAPACITY,0,1,0,0,0);
    reuse->pass &= strcmp(reuse->output,reference->output)==0;
    if(!reuse->pass)failed=1;
    run_case(engine,"en_ru_stream",ru_prefix,en_text,CAPACITY,0,1,0,0,0);
    Case *direction=run_case(engine,"ru_en_after_direction_switch",en_prefix,ru_text,CAPACITY,0,1,0,0,0);
    direction->pass &= strcmp(direction->output,reference->output)==0;
    if(!direction->pass)failed=1;
    run_case(engine,"external_thread_cancel",en_prefix,cancel_text,CAPACITY,2,1,0,0,1);
    Case *recovered=run_case(engine,"reuse_after_thread_cancel",en_prefix,ru_text,CAPACITY,0,1,0,0,0);
    recovered->pass &= strcmp(recovered->output,reference->output)==0;
    if(!recovered->pass)failed=1;
close_engine:
    kat_mlx_free(engine);
    sleep_ms(100);
    for(int i=0;i<case_count;i++) {
        if(atomic_load(&cases[i].late)!=0 || atomic_load(&cases[i].calls)!=cases[i].calls_at_return) {
            no_late=0; cases[i].pass=0; failed=1;
        }
    }
finish:
    if(!write_receipt(argv[5],hardware,memory,argv[1],argv[2],argv[4],
                      engine!=NULL,glossary_clear_ok,count_ok,no_late)) return 68;
    fprintf(stdout,"NATIVE_MLX_SMOKE_%s version=%s cases=%d receipt=%s\n",
            failed?"FAIL":"PASS",argv[4],case_count,argv[5]); fflush(stdout);
    free(runtime_json);
    return failed?1:0;
}
