// Two tiny VST3 plug-ins in one bundle, used only to try Puls's VST3 host against:
// "Puls Test Gain" halves what goes through it (its one knob is the gain), and
// "Puls Test Sine" plays a sine for every note it is handed.
#include "public.sdk/source/vst/vstsinglecomponenteffect.h"
#include "public.sdk/source/main/pluginfactory.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "base/source/fstreamer.h"
#include <cmath>

using namespace Steinberg;
using namespace Steinberg::Vst;

static const FUID gainUID (0x50554C53, 0x47414E31, 0x00000001, 0x00000001);
static const FUID sineUID (0x50554C53, 0x53494E31, 0x00000002, 0x00000002);

class Gain : public SingleComponentEffect {
public:
    static FUnknown *createInstance (void *) { return (IAudioProcessor *)new Gain (); }
    tresult PLUGIN_API initialize (FUnknown *context) override {
        tresult r = SingleComponentEffect::initialize (context);
        if (r != kResultOk) return r;
        addAudioInput (STR16 ("In"), SpeakerArr::kStereo);
        addAudioOutput (STR16 ("Out"), SpeakerArr::kStereo);
        parameters.addParameter (STR16 ("Gain"), nullptr, 0, 0.5, ParameterInfo::kCanAutomate, 1);
        return kResultOk;
    }
    tresult PLUGIN_API process (ProcessData &data) override {
        if (data.inputParameterChanges) {
            for (int32 i = 0; i < data.inputParameterChanges->getParameterCount (); i++) {
                auto *q = data.inputParameterChanges->getParameterData (i);
                ParamValue v; int32 offset;
                if (q && q->getParameterId () == 1 && q->getPoint (q->getPointCount () - 1, offset, v) == kResultOk) gain = v;
            }
        }
        if (data.numInputs == 0 || data.numOutputs == 0) return kResultOk;
        for (int32 c = 0; c < data.outputs[0].numChannels; c++) {
            float *out = data.outputs[0].channelBuffers32[c];
            const float *in = c < data.inputs[0].numChannels ? data.inputs[0].channelBuffers32[c] : nullptr;
            for (int32 i = 0; i < data.numSamples; i++) out[i] = in ? in[i] * (float)gain : 0;
        }
        return kResultOk;
    }
    tresult PLUGIN_API getState (IBStream *state) override { IBStreamer s (state, kLittleEndian); s.writeDouble (gain); return kResultOk; }
    tresult PLUGIN_API setState (IBStream *state) override {
        IBStreamer s (state, kLittleEndian);
        double v = 0.5;
        if (s.readDouble (v)) { gain = v; setParamNormalized (1, v); }
        return kResultOk;
    }
private:
    double gain = 0.5;
};

class Sine : public SingleComponentEffect {
public:
    static FUnknown *createInstance (void *) { return (IAudioProcessor *)new Sine (); }
    tresult PLUGIN_API initialize (FUnknown *context) override {
        tresult r = SingleComponentEffect::initialize (context);
        if (r != kResultOk) return r;
        addAudioOutput (STR16 ("Out"), SpeakerArr::kStereo);
        addEventInput (STR16 ("Notes"), 1);
        return kResultOk;
    }
    tresult PLUGIN_API setupProcessing (ProcessSetup &setup) override { rate = setup.sampleRate; return SingleComponentEffect::setupProcessing (setup); }
    tresult PLUGIN_API process (ProcessData &data) override {
        // Notes are taken at the start of the block: fine for a test.
        if (data.inputEvents) {
            for (int32 i = 0; i < data.inputEvents->getEventCount (); i++) {
                Event e;
                if (data.inputEvents->getEvent (i, e) != kResultOk) continue;
                if (e.type == Event::kNoteOnEvent) { note = e.noteOn.pitch; on = true; }
                else if (e.type == Event::kNoteOffEvent && e.noteOff.pitch == note) on = false;
            }
        }
        if (data.numOutputs == 0) return kResultOk;
        const double step = 440.0 * std::pow (2.0, (note - 69) / 12.0) / rate;
        for (int32 i = 0; i < data.numSamples; i++) {
            const float v = on ? (float)std::sin (2 * M_PI * phase) * 0.3f : 0;
            phase += step; if (phase >= 1) phase -= 1;
            for (int32 c = 0; c < data.outputs[0].numChannels; c++) data.outputs[0].channelBuffers32[c][i] = v;
        }
        return kResultOk;
    }
private:
    double rate = 48000, phase = 0;
    int note = 69;
    bool on = false;
};

BEGIN_FACTORY_DEF ("Puls", "https://localhost", "mailto:nobody@localhost")
    DEF_CLASS2 (INLINE_UID_FROM_FUID (gainUID), PClassInfo::kManyInstances, kVstAudioEffectClass, "Puls Test Gain", 0, "Fx", "1.0.0", kVstVersionString, Gain::createInstance)
    DEF_CLASS2 (INLINE_UID_FROM_FUID (sineUID), PClassInfo::kManyInstances, kVstAudioEffectClass, "Puls Test Sine", 0, "Instrument|Synth", "1.0.0", kVstVersionString, Sine::createInstance)
END_FACTORY
