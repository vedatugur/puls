// A third test plug-in, in a bundle of its own, built the way most VST3 plug-ins are: the part
// that makes sound and the part that holds the knobs are two separate objects, and it brings a
// panel of its own. "Puls Test Split" multiplies the sound by its one knob; its panel is a plain
// coloured view of 360 x 200 that, the moment it is shown, turns the knob to 0.75 the way a
// person dragging it would.
#include "public.sdk/source/vst/vstaudioeffect.h"
#include "public.sdk/source/vst/vsteditcontroller.h"
#include "public.sdk/source/common/pluginview.h"
#include "public.sdk/source/main/pluginfactory.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "base/source/fstreamer.h"
#import <Cocoa/Cocoa.h>
#include <cstring>

using namespace Steinberg;
using namespace Steinberg::Vst;

static const FUID processorUID (0x50554C53, 0x53504C31, 0x00000003, 0x00000003);
static const FUID controllerUID (0x50554C53, 0x53504C32, 0x00000004, 0x00000004);

class SplitProcessor : public AudioEffect {
public:
    SplitProcessor () { setControllerClass (controllerUID); }
    static FUnknown *createInstance (void *) { return (IAudioProcessor *)new SplitProcessor (); }
    tresult PLUGIN_API initialize (FUnknown *context) override {
        tresult r = AudioEffect::initialize (context);
        if (r != kResultOk) return r;
        addAudioInput (STR16 ("In"), SpeakerArr::kStereo);
        addAudioOutput (STR16 ("Out"), SpeakerArr::kStereo);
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
        if (s.readDouble (v)) gain = v;
        return kResultOk;
    }
private:
    double gain = 0.5;
};

class SplitController;

class SplitView : public CPluginView {
public:
    SplitView (EditController *controller) : controller (controller) { ViewRect r (0, 0, 360, 200); setRect (r); }
    tresult PLUGIN_API isPlatformTypeSupported (FIDString type) override { return std::strcmp (type, kPlatformTypeNSView) == 0 ? kResultTrue : kResultFalse; }
    void attachedToParent () override {
        NSView *parent = (__bridge NSView *)systemWindow;
        view = [[NSView alloc] initWithFrame:NSMakeRect (0, 0, 360, 200)];
        view.wantsLayer = YES;
        view.layer.backgroundColor = [NSColor colorWithRed:0.16 green:0.42 blue:0.62 alpha:1].CGColor;
        NSTextField *label = [NSTextField labelWithString:@"Puls Test Split"];
        label.frame = NSMakeRect (20, 150, 300, 24);
        label.textColor = NSColor.whiteColor;
        [view addSubview:label];
        [parent addSubview:view];
        // The knob, turned from the panel.
        controller->beginEdit (1);
        controller->setParamNormalized (1, 0.75);
        controller->performEdit (1, 0.75);
        controller->endEdit (1);
    }
    void removedFromParent () override { [view removeFromSuperview]; view = nil; }
private:
    EditController *controller;
    NSView *__strong view = nil;
};

class SplitController : public EditController {
public:
    static FUnknown *createInstance (void *) { return (IEditController *)new SplitController (); }
    tresult PLUGIN_API initialize (FUnknown *context) override {
        tresult r = EditController::initialize (context);
        if (r != kResultOk) return r;
        parameters.addParameter (STR16 ("Gain"), nullptr, 0, 0.5, ParameterInfo::kCanAutomate, 1);
        return kResultOk;
    }
    tresult PLUGIN_API setComponentState (IBStream *state) override {
        IBStreamer s (state, kLittleEndian);
        double v = 0.5;
        if (s.readDouble (v)) setParamNormalized (1, v);
        return kResultOk;
    }
    IPlugView *PLUGIN_API createView (FIDString name) override {
        return std::strcmp (name, ViewType::kEditor) == 0 ? new SplitView (this) : nullptr;
    }
};

BEGIN_FACTORY_DEF ("Puls", "https://localhost", "mailto:nobody@localhost")
    DEF_CLASS2 (INLINE_UID_FROM_FUID (processorUID), PClassInfo::kManyInstances, kVstAudioEffectClass, "Puls Test Split", Vst::kDistributable, "Fx", "1.0.0", kVstVersionString, SplitProcessor::createInstance)
    DEF_CLASS2 (INLINE_UID_FROM_FUID (controllerUID), PClassInfo::kManyInstances, kVstComponentControllerClass, "Puls Test Split Controller", 0, "", "1.0.0", kVstVersionString, SplitController::createInstance)
END_FACTORY
