// Stereo sample player for Salamander V3, Headroom Piano and VCSL Keys.
// The pitch and velocity tables follow the CC BY 3.0 SFZ mapping (see Credits).
#include "Grand.h"
#include <fcntl.h>
#include <math.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

enum { rate = 48000, nSamples = 614, nVoices = 192, queueSize = 8192 };
typedef struct { uint64_t offset; uint32_t length, start; } Entry;
// PLGRAND2 stores one region per SFZ rule. Audio is stereo float PCM at the
// recording's native rate. Metadata and sample offsets are checked at load time.
typedef struct {
    Entry pcm;
    uint8_t lo, hi, velLo, velHi, root, pedalLo, pedalHi, trigger;
    float sampleRate, tune, gain, velPower, attack, release, rtDecay, decay, sustain, sequence;
} Region;
typedef struct { char magic[8]; uint32_t sampleRate, count; } Index;
_Static_assert(sizeof(Index)==16 && sizeof(Entry)==16 && sizeof(Region)==64, "Bank layout");

typedef struct { const float *data; uint32_t frames; } Sample;
typedef struct { uint8_t status, a, b; } Event;
typedef struct {
    uint8_t sustain, soft, sostenuto;
    float volume, expression, panL, panR;
    double bend;
} Channel;
typedef struct {
    const Sample *sample;
    const Region *region;
    float attackStep;
    uint8_t sequence;
    double position, rate;
    float gain, decay, left, right, micL, micR;
    int age;
    uint8_t key, ch, velocity;
    unsigned down:1, latched:1, released:1, noise:1;
} Voice;
struct PLGrand {
    const Index *bank;
    const Region *regions;
    uint8_t sequence[16][128];
    size_t size;
    Sample sounds[nSamples];
    Channel channels[16];
    Voice voices[nVoices];
    Event events[queueSize];
    atomic_uint read, write;
    atomic_bool overflow;
};

static Channel initialChannel(void) {
    return (Channel){.volume=1, .expression=1, .panL=1, .panR=1, .bend=1};
}

void PLGrandDestroy(PLGrand *g) {
    if (!g) return;
    if (g->bank) munmap((void *)g->bank, g->size);
    free(g);
}

static int inRange(float v, float lo, float hi) {
    return isfinite(v) && v>=lo && v<=hi;
}

static int validRegion(const Region *r) {
    return r->lo<=r->hi && r->hi<128 && r->velLo<=r->velHi && r->velHi<128 &&
        r->root<128 && r->pedalLo<=r->pedalHi && r->pedalHi<128 && r->trigger<=1 &&
        inRange(r->sampleRate,8000,192000) && inRange(r->tune,-1200,1200) &&
        inRange(r->gain,0,4096) && inRange(r->velPower,0,6) &&
        inRange(r->attack,0,10) && inRange(r->release,0,60) &&
        inRange(r->rtDecay,0,120) && inRange(r->decay,0,120) && inRange(r->sustain,0,1) &&
        (r->sequence==0 || r->sequence==1 || r->sequence==2);
}

PLGrand *PLGrandCreate(const char *path) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < (off_t)sizeof(Index)) {
        close(fd);
        return NULL;
    }
    const Index *bank = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (bank == MAP_FAILED) return NULL;
    PLGrand *g = calloc(1, sizeof(*g));
    if (!g) { munmap((void *)bank, st.st_size); return NULL; }
    g->bank = bank;
    g->size = st.st_size;
    if (bank->sampleRate!=rate || !bank->count || bank->count>nSamples) goto invalid;
    if (memcmp(bank->magic, "PLGRAND2", 8)==0) {
        g->regions=(const Region *)(bank+1);
    } else if (memcmp(bank->magic,"PLGRAND1",8)!=0 || bank->count!=nSamples) {
        goto invalid;
    }
    const Entry *entries=(const Entry *)(bank+1);
    size_t header=sizeof(Index)+bank->count*(g->regions ? sizeof(Region) : sizeof(Entry));
    if (header>g->size) goto invalid;
    for (unsigned i=0; i<bank->count; i++) {
        if (g->regions && !validRegion(&g->regions[i])) goto invalid;
        Entry e = g->regions ? g->regions[i].pcm : entries[i];
        if (e.offset < header || e.offset % 8 || e.offset > g->size ||
            e.length > (g->size - e.offset) / 8 || e.length > 192000u*240 ||
            e.start >= e.length || e.length - e.start < 8) goto invalid;
        const float *data = (const float *)((const char *)bank + e.offset) + 2ull * e.start;
        g->sounds[i] = (Sample){data, e.length - e.start};
        // Warm the attack on the control thread. Long decays are shared file-backed pages.
        volatile const float *attack = data;
        for (unsigned j=0; j<g->sounds[i].frames && j<8192; j+=2048) (void)attack[j*2];
    }
    for (int c=0; c<16; c++) g->channels[c] = initialChannel();
    atomic_init(&g->read, 0);
    atomic_init(&g->write, 0);
    atomic_init(&g->overflow, 0);
    return g;
invalid:
    PLGrandDestroy(g);
    return NULL;
}

void PLGrandSend(PLGrand *g, uint8_t status, uint8_t a, uint8_t b) {
    if (a >= 128 || b >= 128) return;
    unsigned i = atomic_load_explicit(&g->write, memory_order_relaxed);
    unsigned next = (i+1) % queueSize;
    if (next == atomic_load_explicit(&g->read, memory_order_acquire)) {
        atomic_store_explicit(&g->overflow, 1, memory_order_release);
        return;
    }
    g->events[i] = (Event){status,a,b};
    atomic_store_explicit(&g->write, next, memory_order_release);
}

void PLGrandStop(PLGrand *g, int immediate) {
    PLGrandSend(g, 0xff, immediate!=0, 0);
}

static Voice *allocate(PLGrand *g) {
    Voice *quietest = g->voices;
    float cost = INFINITY;
    for (int i=0; i<nVoices; i++) {
        Voice *v = &g->voices[i];
        if (!v->sample) return v;
        float weight = v->gain * (v->down ? 10.f : v->noise ? 0.2f : 1.f) /
                       (1.f + v->age/(float)rate);
        if (weight < cost) { cost=weight; quietest=v; }
    }
    return quietest;
}

static const int cents[30] = {10,13,11,-3,-9,-9,-11,-7,-4,0,-6,-3,-3,-6,-3,0,
                               -4,-8,-8,-5,-7,-8,-12,-13,-12,-17,-17,-27,-38,-38};
// Close spaced stereo microphones produce very different left/right ratios
// on adjoining keys. Use one gentle trim per root (all 16 layers share it),
// preserving summed energy, the piano spread and the original stereo phase.
static const float micL[30] = {
    0.97545f,0.95368f,0.96581f,0.97073f,0.96303f,0.96384f,
    1.02114f,0.94572f,0.97758f,0.91469f,1.20298f,0.95419f,
    1.04984f,1.27963f,1.08547f,1.02665f,1.44023f,1.20544f,
    1.53393f,1.14298f,1.20362f,0.89627f,1.40172f,0.88707f,
    0.87330f,0.87492f,0.89990f,0.92366f,0.88477f,0.94879f};
static const float micR[30] = {
    1.05324f,1.12700f,1.07490f,1.05764f,1.07528f,1.06926f,
    0.97545f,1.11543f,1.03264f,1.28231f,0.90411f,1.07092f,
    0.96047f,0.90341f,0.94619f,0.97882f,0.90872f,0.92305f,
    0.96784f,0.93894f,0.93061f,1.16745f,0.92245f,1.17804f,
    1.22825f,1.20073f,1.11182f,1.06648f,1.13185f,1.03441f};
static int rootFor(int key) {
    int i = (key - 20) / 3;
    return i<0 ? 0 : i>29 ? 29 : i;
}
static double tuning(int key, int i) {
    return exp2((key - (21+3*i) + cents[i]*0.01) / 12.0);
}
static int layerFor(int velocity) {
    static const int upper[16] = {26,34,36,43,46,50,56,64,72,80,88,96,104,112,120,127};
    int layer=0;
    while (layer<15 && velocity>upper[layer]) layer++;
    return layer;
}
static float damping(float seconds) {
    // 60 dB decay time.
    return expf(-6.90775528f / (rate * seconds));
}
// Choose the matching recorded note, including the mic layers of Headroom
// and the independent pedal and round-robin recordings on the VCSL pianos.
static void mappedNote(PLGrand *g, int ch, int key, int velocity, int sequence,
                       int release, float elapsed) {
    Channel *c=&g->channels[ch];
    const int mappedKey=key<21 ? 21 : key>108 ? 108 : key;
    const int pedal=c->sustain==64 ? 65 : c->sustain;
    const float soft=c->soft/127.f;
    const int touch=(int)fmaxf(1,roundf(velocity*(1.f-0.20f*soft)));
    for (uint32_t i=0; i<g->bank->count; i++) {
        const Region *r=&g->regions[i];
        if (r->trigger!=release || mappedKey<r->lo || mappedKey>r->hi ||
            touch<r->velLo || touch>r->velHi || pedal<r->pedalLo ||
            pedal>r->pedalHi || (r->sequence && r->sequence!=sequence)) continue;
        float gain=r->gain*powf(velocity/127.f,r->velPower)*(1.f-0.29f*soft);
        if (release) {
            // The region has a recorded damper sound. Avoid bringing back a
            // note that has been held for several seconds at full strength.
            gain *= powf(10.f, -fmaxf(2.f,r->rtDecay)*elapsed/20.f);
        }
        Voice *v=allocate(g);
        if (release && v->sample && !v->noise) continue;
        double speed=r->sampleRate/(double)rate * exp2((key-r->root + r->tune*0.01)/12.0);
        *v=(Voice){.sample=&g->sounds[i],.region=r,.rate=speed,.gain=gain,
            .decay=1,.micL=1,.micR=1,.key=key,.ch=ch,.velocity=velocity,
            .down=!release,.noise=release,.sequence=sequence,
            .left=c->volume*c->expression*c->panL,.right=c->volume*c->expression*c->panR,
            .attackStep=1.f/fmaxf(24.f,r->attack*rate)};
    }
}

static void strike(PLGrand *g, int ch, int key, int velocity) {
    Channel *c = &g->channels[ch];
    for (int i=0; i<nVoices; i++) {
        Voice *v = &g->voices[i];
        if (!v->sample || v->ch!=ch || v->key!=key || v->noise) continue;
        v->down = 0;
        v->released = 1;
        v->decay = fminf(v->decay, damping(c->sustain>=64 ? 0.60f : 0.15f));
    }
    if (g->regions) {
        const int seq=(g->sequence[ch][key]++ & 1) + 1;
        mappedNote(g,ch,key,velocity,seq,0,0);
        return;
    }
    float soft = c->soft / 127.f;
    int source = rootFor(key);
    int layer = layerFor((int)roundf(velocity*(1.f-0.20f*soft)));
    float gain = powf(velocity/127.f,1.46f) * (1.f-0.29f*soft);
    Voice *v = allocate(g);
    *v = (Voice){.sample=&g->sounds[30*layer+source], .rate=tuning(key,source),
        .gain=gain, .decay=1, .micL=micL[source], .micR=micR[source], .key=key, .ch=ch, .velocity=velocity, .down=1,
        .left=c->volume*c->expression*c->panL, .right=c->volume*c->expression*c->panR};
}

static void releaseSample(PLGrand *g, const Voice *key, int index, double speed, float gain) {
    if (gain < 0.00008f) return;
    Voice *v = allocate(g);
    if (v == key || (v->sample && !v->noise)) return;
    *v = (Voice){.sample=&g->sounds[index], .rate=speed, .gain=gain,
        .decay=1, .ch=key->ch, .key=key->key, .noise=1,
        .left=key->left, .right=key->right, .micL=key->micL, .micR=key->micR};
}

// A damper can drop long after key-up. Take the duration since the attack
// into account so that the release of an old, quiet note cannot jump in level.
static void damp(PLGrand *g, Voice *v) {
    if (!v->sample || v->down || v->latched || v->released || v->noise) return;
    int pedal = g->channels[v->ch].sustain;
    if (v->region) {
        float seconds=fmaxf(0.01f,v->region->release);
        if (pedal>=64 && seconds<3) return;
        if (seconds<3) seconds*=1.f+2.f*(pedal/64.f)*(pedal/64.f);
        v->released=1;
        v->decay=damping(seconds);
        mappedNote(g,v->ch,v->key,v->velocity,v->sequence,1,v->age/(float)rate);
        return;
    }
    if (pedal >= 64 && v->key < 89) return;
    v->released = 1;
    float seconds = v->key >= 89 ? 3.5f : (0.30f + 0.0055f*(88-v->key));
    if (v->key < 89) seconds *= 1.f + 2.f * (pedal/64.f) * (pedal/64.f);
    v->decay = damping(seconds);
    if (v->key >= 21 && v->key <= 88) {
        int root = rootFor(v->key);
        float elapsed = v->age/(float)rate;
        float gain = v->gain * expf(-0.95f * elapsed);
        int soft = v->velocity < 45;
        releaseSample(g,v,(soft ? 503 : 480)+root, v->rate, gain*(soft ? 0.40f : 0.28f));
    }
}

static void keyUp(PLGrand *g, Voice *v) {
    if (!v->sample || !v->down || v->noise) return;
    v->down=0;
    if (!v->region && v->key>=21 && v->key<=108) {
        float strength=v->gain * expf(-0.35f*v->age/rate);
        releaseSample(g,v,526+v->key-21,1,0.008f*strength);
    }
    damp(g,v);
}

static void control(PLGrand *g, int ch, int cc, int value) {
    Channel *c = &g->channels[ch];
    switch (cc) {
        case 7: c->volume=value/100.f; return;
        case 11: c->expression=value/127.f; return;
        case 10: {
            float angle=(value-64)*(0.78539816f/(value<64 ? 64.f : 63.f));
            c->panL=cosf(angle)-sinf(angle); c->panR=cosf(angle)+sinf(angle); return;
        }
        case 64: c->sustain=value; break;
        case 66: if ((c->sostenuto>=64)==(value>=64)) return;
                 c->sostenuto=value; break;
        case 67: c->soft=value; return;
        case 120: case 123: break;
        case 121: *c=initialChannel(); break;
        default: return;
    }
    for (int i=0; i<nVoices; i++) {
        Voice *v = &g->voices[i];
        if (!v->sample || v->ch!=ch) continue;
        if (cc==120) { v->sample=NULL; continue; }
        if (cc==123) { keyUp(g,v); continue; }
        if (cc==66) v->latched=value>=64 && v->down;
        if (cc==121) v->latched=0;
        damp(g,v);
    }
}

static void stop(PLGrand *g, int immediate) {
    for (int ch=0; ch<16; ch++) g->channels[ch]=initialChannel();
    for (int i=0; i<nVoices; i++) {
        Voice *v = &g->voices[i];
        if (!v->sample) continue;
        if (immediate) { v->sample=NULL; continue; }
        v->latched=0;
        keyUp(g,v);
        damp(g,v);
        v->decay=fminf(v->decay,damping(0.8f));
    }
}

static void handle(PLGrand *g, Event e) {
    int ch = e.status & 15;
    if (e.status == 0xff) { stop(g,e.a); return; }
    switch (e.status>>4) {
        case 9:
            if (e.b) { strike(g,ch,e.a,e.b); break; }
            // Note-on with zero velocity is a note-off.
            // fall through
        case 8:
            for (int i=0; i<nVoices; i++) {
                Voice *v = &g->voices[i];
                if (v->ch==ch && v->key==e.a) keyUp(g,v);
            }
            break;
        case 11: control(g,ch,e.a,e.b); break;
        case 14: g->channels[ch].bend=exp2(((int)e.a+128*e.b-8192)/49152.0); break;
    }
}

static inline float interpolate(const float *x, float t) {
    float a=x[-2], b=x[0], c=x[2], d=x[4];
    return b + 0.5f*t*((c-a) + t*((2*a-5*b+4*c-d) + t*(3*(b-c)+d-a)));
}

void PLGrandRender(PLGrand *g, float *left, float *right, uint32_t frames) {
    unsigned i=atomic_load_explicit(&g->read, memory_order_relaxed);
    unsigned end=atomic_load_explicit(&g->write, memory_order_acquire);
    while (i!=end) {
        handle(g,g->events[i]);
        i=(i+1)%queueSize;
    }
    atomic_store_explicit(&g->read,end,memory_order_release);
    if (atomic_exchange_explicit(&g->overflow,0,memory_order_acq_rel)) stop(g,1);
    memset(left,0,frames*sizeof(float));
    memset(right,0,frames*sizeof(float));
    for (int n=0; n<nVoices; n++) {
        Voice *v=&g->voices[n];
        if (!v->sample) continue;
        const Sample *s=v->sample;
        Channel *c=&g->channels[v->ch];
        double increment=v->rate*c->bend;
        const float attack=v->region ? v->attackStep : 1.f/36.f;
        const float decayFrames=v->region ? v->region->decay*rate : 0;
        float level=c->volume*c->expression;
        float targetL=level*c->panL, targetR=level*c->panR;
        for (uint32_t j=0; j<frames; j++) {
            uint32_t frame=(uint32_t)v->position;
            if (frame>=s->frames-2 || v->gain<0.000002f) { v->sample=NULL; break; }
            float fraction=(float)(v->position-frame);
            const float *pcm=s->data+2ull*(frame ? frame : 1);
            float ramp=fminf(1.f, fminf(v->age*attack, (s->frames-frame)*(1.f/240.f)));
            if (decayFrames>0) {
                float amount=fminf(1.f,fmaxf(0.f,(v->age-1.f/attack)/decayFrames));
                ramp *= 1.f-(1.f-v->region->sustain)*amount;
            }
            float amp=v->gain*ramp;
            v->left += (targetL-v->left)*0.008f;
            v->right += (targetR-v->right)*0.008f;
            left[j] += interpolate(pcm, fraction)*amp*v->left*v->micL;
            right[j] += interpolate(pcm+1, fraction)*amp*v->right*v->micR;
            v->age++;
            v->position += increment;
            v->gain *= v->decay;
        }
    }
}
