#include "vst3host.h"

#include "public.sdk/source/vst/hosting/module.h"
#include "public.sdk/source/vst/hosting/plugprovider.h"
#include "public.sdk/source/vst/hosting/hostclasses.h"
#include "public.sdk/source/vst/hosting/eventlist.h"
#include "public.sdk/source/vst/hosting/parameterchanges.h"
#include "public.sdk/source/common/memorystream.h"
#include "public.sdk/source/vst/utility/stringconvert.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstmidicontrollers.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "pluginterfaces/gui/iplugview.h"
#import <Cocoa/Cocoa.h>

#include <atomic>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

using namespace Steinberg;
using namespace Steinberg::Vst;

namespace {

// What every plug-in is told about its host.
HostApplication &host () {
    static HostApplication app;
    static bool told = (PluginContextFactory::instance ().setPluginContext (&app), true);
    (void)told;
    return app;
}

// Knob moves made in the plug-in's own panel, kept until the audio thread can hand them to the processor.
class Handler : public IComponentHandler {
public:
    std::mutex lock;
    std::vector<std::pair<ParamID, ParamValue>> edits;
    // Who wants to know of them, if anyone.
    vst3_edited told = nullptr;
    void *context = nullptr;

    tresult PLUGIN_API beginEdit (ParamID) override { return kResultOk; }
    tresult PLUGIN_API performEdit (ParamID id, ParamValue value) override {
        vst3_edited tell; void *to;
        {
            std::lock_guard<std::mutex> guard (lock);
            if (edits.size () < 4096) edits.emplace_back (id, value);
            tell = told; to = context;
        }
        if (tell) tell (to, id, value);
        return kResultOk;
    }
    tresult PLUGIN_API endEdit (ParamID) override { return kResultOk; }
    tresult PLUGIN_API restartComponent (int32) override { return kResultOk; }
    tresult PLUGIN_API queryInterface (const TUID iid, void **obj) override {
        if (FUnknownPrivate::iidEqual (iid, IComponentHandler::iid) || FUnknownPrivate::iidEqual (iid, FUnknown::iid)) { *obj = this; return kResultOk; }
        *obj = nullptr;
        return kNoInterface;
    }
    uint32 PLUGIN_API addRef () override { return 1; }
    uint32 PLUGIN_API release () override { return 1; }
};

// The frame a plug-in's panel sits in: when the panel asks for another size, its window follows.
class Frame : public IPlugFrame {
public:
    __weak NSView *parent = nil;

    tresult PLUGIN_API resizeView (IPlugView *view, ViewRect *size) override {
        if (!view || !size) return kInvalidArgument;
        NSView *p = parent;
        if (p && p.window) [p.window setContentSize:NSMakeSize (size->getWidth (), size->getHeight ())];
        view->onSize (size);
        return kResultOk;
    }
    tresult PLUGIN_API queryInterface (const TUID iid, void **obj) override {
        if (FUnknownPrivate::iidEqual (iid, IPlugFrame::iid) || FUnknownPrivate::iidEqual (iid, FUnknown::iid)) { *obj = this; return kResultOk; }
        *obj = nullptr;
        return kNoInterface;
    }
    uint32 PLUGIN_API addRef () override { return 1; }
    uint32 PLUGIN_API release () override { return 1; }
};

void copy (char *to, int size, const std::string &text) {
    if (!to || size <= 0) return;
    std::strncpy (to, text.c_str (), size - 1);
    to[size - 1] = 0;
}

} // namespace

struct vst3_plugin {
    VST3::Hosting::Module::Ptr module;
    IPtr<PlugProvider> provider;
    IPtr<IComponent> component;
    IPtr<IEditController> controller;
    IPtr<IAudioProcessor> processor;
    IPtr<IPlugView> view;
    Handler handler;
    Frame frame;
    EventList events, eventsOut;
    ParameterChanges changes, changesOut;
    ProcessContext context {};
    bool instrument = false;
    bool active = false;
    double sampleRate = 48000;
    int maxFrames = 4096;
    // The sound buses as the plug-in declares them; only the first of each way carries Puls's stereo pair.
    std::vector<AudioBusBuffers> ins, outs;
    std::vector<std::vector<float *>> inPointers, outPointers;
    std::vector<float> inL, inR, spare, silence;
    int inChannels = 0, outChannels = 0;
    // The parameter the instrument moves with the pitch wheel, asked for once when it is opened.
    ParamID bendParam = kNoParamId;
};

extern "C" {

void vst3_module_paths (void *context, void (*each) (void *, const char *)) {
    for (const auto &path : VST3::Hosting::Module::getModulePaths ()) each (context, path.c_str ());
}

int vst3_scan (const char *path, void *context, vst3_found found) {
    host ();
    std::string error;
    auto module = VST3::Hosting::Module::create (path, error);
    if (!module) return -1;
    int count = 0;
    for (const auto &info : module->getFactory ().classInfos ()) {
        if (info.category () != kVstAudioEffectClass) continue;
        const std::string sub = info.subCategoriesString ();
        found (context, path, info.ID ().toString ().c_str (), info.name ().c_str (), info.vendor ().c_str (),
               sub.find ("Instrument") != std::string::npos ? 1 : 0);
        count += 1;
    }
    return count;
}

int vst3_prepare (vst3_plugin *p, double sampleRate, int maxFrames) {
    if (!p || !p->processor) return 0;
    if (p->active) { p->processor->setProcessing (false); p->component->setActive (false); p->active = false; }
    p->sampleRate = sampleRate;
    p->maxFrames = maxFrames;
    const int32 inBuses = p->component->getBusCount (kAudio, kInput), outBuses = p->component->getBusCount (kAudio, kOutput);

    // Ask for stereo on the first bus each way and leave the rest as the plug-in has them.
    std::vector<SpeakerArrangement> inArr (inBuses), outArr (outBuses);
    for (int32 i = 0; i < inBuses; i++) p->processor->getBusArrangement (kInput, i, inArr[i]);
    for (int32 i = 0; i < outBuses; i++) p->processor->getBusArrangement (kOutput, i, outArr[i]);
    if (inBuses > 0) inArr[0] = SpeakerArr::kStereo;
    if (outBuses > 0) outArr[0] = SpeakerArr::kStereo;
    p->processor->setBusArrangements (inBuses ? inArr.data () : nullptr, inBuses, outBuses ? outArr.data () : nullptr, outBuses);
    for (int32 i = 0; i < inBuses; i++) p->processor->getBusArrangement (kInput, i, inArr[i]);
    for (int32 i = 0; i < outBuses; i++) p->processor->getBusArrangement (kOutput, i, outArr[i]);

    for (int32 i = 0; i < inBuses; i++) p->component->activateBus (kAudio, kInput, i, i == 0);
    for (int32 i = 0; i < outBuses; i++) p->component->activateBus (kAudio, kOutput, i, i == 0);
    if (p->component->getBusCount (kEvent, kInput) > 0) p->component->activateBus (kEvent, kInput, 0, true);

    p->inL.assign (maxFrames, 0); p->inR.assign (maxFrames, 0);
    p->spare.assign (maxFrames, 0); p->silence.assign (maxFrames, 0);
    p->ins.assign (inBuses, AudioBusBuffers ()); p->outs.assign (outBuses, AudioBusBuffers ());
    p->inPointers.assign (inBuses, {}); p->outPointers.assign (outBuses, {});
    for (int32 i = 0; i < inBuses; i++) {
        const int32 channels = SpeakerArr::getChannelCount (inArr[i]);
        p->inPointers[i].assign (channels, p->silence.data ());
        p->ins[i].numChannels = channels;
        p->ins[i].channelBuffers32 = p->inPointers[i].data ();
        p->ins[i].silenceFlags = i == 0 ? 0 : ~0ull;
    }
    for (int32 i = 0; i < outBuses; i++) {
        const int32 channels = SpeakerArr::getChannelCount (outArr[i]);
        p->outPointers[i].assign (channels, p->spare.data ());
        p->outs[i].numChannels = channels;
        p->outs[i].channelBuffers32 = p->outPointers[i].data ();
    }
    p->inChannels = inBuses ? p->ins[0].numChannels : 0;
    p->outChannels = outBuses ? p->outs[0].numChannels : 0;

    ProcessSetup setup { kRealtime, kSample32, maxFrames, sampleRate };
    if (p->processor->setupProcessing (setup) != kResultOk) return 0;
    if (p->component->setActive (true) != kResultOk) return 0;
    p->processor->setProcessing (true);
    p->active = true;
    p->context = ProcessContext ();
    p->context.sampleRate = sampleRate;
    p->context.tempo = 120;
    p->context.timeSigNumerator = 4; p->context.timeSigDenominator = 4;
    p->context.state = ProcessContext::kPlaying | ProcessContext::kTempoValid | ProcessContext::kTimeSigValid | ProcessContext::kProjectTimeMusicValid;
    return 1;
}

vst3_plugin *vst3_open (const char *path, const char *uid, double sampleRate, int maxFrames, char *error, int errorSize) {
    host ();
    std::string reason;
    auto module = VST3::Hosting::Module::create (path, reason);
    if (!module) { copy (error, errorSize, reason.empty () ? "modül yüklenemedi" : reason); return nullptr; }
    for (const auto &info : module->getFactory ().classInfos ()) {
        if (info.category () != kVstAudioEffectClass) continue;
        if (uid && *uid && info.ID ().toString () != uid) continue;
        auto *p = new vst3_plugin ();
        p->module = module;
        p->provider = owned (new PlugProvider (module->getFactory (), info, true));
        if (!p->provider->initialize ()) { copy (error, errorSize, "eklenti başlatılamadı"); delete p; return nullptr; }
        p->component = p->provider->getComponentPtr ();
        p->controller = p->provider->getControllerPtr ();
        p->processor = FUnknownPtr<IAudioProcessor> (p->component).get ();
        if (!p->component || !p->processor) { copy (error, errorSize, "eklenti ses işleyemiyor"); delete p; return nullptr; }
        p->instrument = info.subCategoriesString ().find ("Instrument") != std::string::npos;
        if (p->controller) p->controller->setComponentHandler (&p->handler);
        p->changes.setMaxParameters (64);
        p->changesOut.setMaxParameters (64);
        if (FUnknownPtr<IMidiMapping> mapping (p->controller); mapping) {
            ParamID id = kNoParamId;
            if (mapping->getMidiControllerAssignment (0, 0, kPitchBend, id) == kResultOk) p->bendParam = id;
        }
        if (!vst3_prepare (p, sampleRate, maxFrames)) { copy (error, errorSize, "eklenti bu ses biçimini kabul etmedi"); vst3_close (p); return nullptr; }
        return p;
    }
    copy (error, errorSize, "bu dosyada böyle bir eklenti yok");
    return nullptr;
}

void vst3_close (vst3_plugin *p) {
    if (!p) return;
    vst3_close_view (p);
    if (p->active) { p->processor->setProcessing (false); p->component->setActive (false); }
    if (p->controller) p->controller->setComponentHandler (nullptr);
    p->processor = nullptr;
    p->controller = nullptr;
    p->component = nullptr;
    p->provider = nullptr;
    delete p;
}

int vst3_is_instrument (vst3_plugin *p) { return p && p->instrument ? 1 : 0; }

void vst3_set_tempo (vst3_plugin *p, double bpm) { if (p && bpm > 0) p->context.tempo = bpm; }

void vst3_note (vst3_plugin *p, int note, int velocity, int offset) {
    if (!p) return;
    Event e {};
    e.busIndex = 0;
    e.sampleOffset = offset < 0 ? 0 : offset;
    if (velocity > 0) {
        e.type = Event::kNoteOnEvent;
        e.noteOn.channel = 0; e.noteOn.pitch = (int16)note; e.noteOn.velocity = velocity / 127.f; e.noteOn.noteId = -1;
    } else {
        e.type = Event::kNoteOffEvent;
        e.noteOff.channel = 0; e.noteOff.pitch = (int16)note; e.noteOff.velocity = 0; e.noteOff.noteId = -1;
    }
    p->events.addEvent (e);
}

void vst3_bend (vst3_plugin *p, float bend, int offset) {
    if (!p || p->bendParam == kNoParamId) return;
    int32 index = 0;
    if (auto *queue = p->changes.addParameterData (p->bendParam, index)) {
        int32 point = 0;
        queue->addPoint (offset < 0 ? 0 : offset, 0.5 + 0.5 * (bend < -1 ? -1 : bend > 1 ? 1 : bend), point);
    }
}

int vst3_process (vst3_plugin *p, const float *inL, const float *inR, float *outL, float *outR, int frames) {
    if (!p || !p->active || frames > p->maxFrames || p->outChannels == 0) return 0;
    const size_t bytes = (size_t)frames * sizeof (float);
    if (p->inChannels > 0) {
        if (inL) std::memcpy (p->inL.data (), inL, bytes); else std::memset (p->inL.data (), 0, bytes);
        if (inR) std::memcpy (p->inR.data (), inR, bytes); else std::memset (p->inR.data (), 0, bytes);
        p->inPointers[0][0] = p->inL.data ();
        if (p->inChannels > 1) p->inPointers[0][1] = p->inR.data ();
    }
    p->outPointers[0][0] = outL;
    if (p->outChannels > 1) p->outPointers[0][1] = outR;
    for (auto &bus : p->outs) bus.silenceFlags = 0;

    // Knob moves from the panel go in with this block. The panel's thread is never waited for.
    if (p->handler.lock.try_lock ()) {
        for (const auto &edit : p->handler.edits) {
            int32 index = 0;
            if (auto *queue = p->changes.addParameterData (edit.first, index)) { int32 point = 0; queue->addPoint (0, edit.second, point); }
        }
        p->handler.edits.clear ();
        p->handler.lock.unlock ();
    }

    ProcessData data;
    data.processMode = kRealtime;
    data.symbolicSampleSize = kSample32;
    data.numSamples = frames;
    data.numInputs = (int32)p->ins.size ();
    data.numOutputs = (int32)p->outs.size ();
    data.inputs = p->ins.empty () ? nullptr : p->ins.data ();
    data.outputs = p->outs.data ();
    data.inputEvents = &p->events;
    data.outputEvents = &p->eventsOut;
    data.inputParameterChanges = &p->changes;
    data.outputParameterChanges = &p->changesOut;
    data.processContext = &p->context;
    const tresult result = p->processor->process (data);
    p->context.projectTimeSamples += frames;
    p->context.projectTimeMusic += (double)frames / p->sampleRate * p->context.tempo / 60.0;
    p->events.clear (); p->eventsOut.clear ();
    p->changes.clearQueue (); p->changesOut.clearQueue ();
    if (result != kResultOk) return 0;
    if (p->outChannels == 1) std::memcpy (outR, outL, bytes);
    return 1;
}

int vst3_get_state (vst3_plugin *p, void **data, int *size) {
    if (!p || !data || !size) return 0;
    MemoryStream component, controller;
    p->component->getState (&component);
    if (p->controller) p->controller->getState (&controller);
    const int32 first = (int32)component.getSize (), second = (int32)controller.getSize ();
    char *block = (char *)std::malloc (sizeof (int32) + first + second);
    std::memcpy (block, &first, sizeof (int32));
    if (first) std::memcpy (block + sizeof (int32), component.getData (), first);
    if (second) std::memcpy (block + sizeof (int32) + first, controller.getData (), second);
    *data = block;
    *size = (int)(sizeof (int32) + first + second);
    return 1;
}

int vst3_set_state (vst3_plugin *p, const void *data, int size) {
    if (!p || !data || size < (int)sizeof (int32)) return 0;
    int32 first = 0;
    std::memcpy (&first, data, sizeof (int32));
    if (first < 0 || first > size - (int)sizeof (int32)) return 0;
    const char *bytes = (const char *)data + sizeof (int32);
    if (first > 0) {
        MemoryStream component ((void *)bytes, first);
        p->component->setState (&component);
        if (p->controller) { MemoryStream again ((void *)bytes, first); p->controller->setComponentState (&again); }
    }
    const int second = size - (int)sizeof (int32) - first;
    if (second > 0 && p->controller) { MemoryStream controller ((void *)(bytes + first), second); p->controller->setState (&controller); }
    return 1;
}

void vst3_free (void *data) { std::free (data); }

int vst3_param_count (vst3_plugin *p) { return p && p->controller ? p->controller->getParameterCount () : 0; }

int vst3_param_info (vst3_plugin *p, int index, unsigned int *id, char *name, int nameSize) {
    if (!p || !p->controller) return 0;
    ParameterInfo info {};
    if (p->controller->getParameterInfo (index, info) != kResultOk) return 0;
    if (id) *id = info.id;
    copy (name, nameSize, Vst::StringConvert::convert (info.title));
    return (info.flags & (ParameterInfo::kIsReadOnly | ParameterInfo::kIsHidden)) ? 0 : 1;
}

double vst3_param_get (vst3_plugin *p, unsigned int id) { return p && p->controller ? p->controller->getParamNormalized (id) : 0; }

void vst3_param_set (vst3_plugin *p, unsigned int id, double value) {
    if (!p || !p->controller) return;
    p->controller->setParamNormalized (id, value);
    p->handler.performEdit (id, value);
}

void vst3_watch (vst3_plugin *p, void *context, vst3_edited told) {
    if (!p) return;
    std::lock_guard<std::mutex> guard (p->handler.lock);
    p->handler.told = told;
    p->handler.context = context;
}

void vst3_param_text (vst3_plugin *p, unsigned int id, char *text, int textSize) {
    if (!p || !p->controller) { copy (text, textSize, ""); return; }
    String128 string {};
    p->controller->getParamStringByValue (id, p->controller->getParamNormalized (id), string);
    copy (text, textSize, Vst::StringConvert::convert (string));
}

int vst3_open_view (vst3_plugin *p, void *nsView, int *width, int *height) {
    if (!p || !p->controller || !nsView) return 0;
    vst3_close_view (p);
    IPtr<IPlugView> view = owned (p->controller->createView (ViewType::kEditor));
    if (!view || view->isPlatformTypeSupported (kPlatformTypeNSView) != kResultTrue) return 0;
    p->frame.parent = (__bridge NSView *)nsView;
    view->setFrame (&p->frame);
    ViewRect rect;
    if (view->getSize (&rect) != kResultOk) rect = ViewRect (0, 0, 480, 320);
    if (view->attached (nsView, kPlatformTypeNSView) != kResultOk) return 0;
    // Some panels (Kontakt) only know their size once they are in a window: ask again now.
    ViewRect after;
    if (view->getSize (&after) == kResultOk && after.getWidth () > 50 && after.getHeight () > 50) rect = after;
    if (width) *width = rect.getWidth ();
    if (height) *height = rect.getHeight ();
    p->view = view;
    return 1;
}

void vst3_close_view (vst3_plugin *p) {
    if (!p || !p->view) return;
    p->view->setFrame (nullptr);
    p->view->removed ();
    p->view = nullptr;
    p->frame.parent = nil;
}

} // extern "C"
