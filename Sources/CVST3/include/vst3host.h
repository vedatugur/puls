// A plain C face over Steinberg's VST3 hosting classes, for Puls to load VST3 plug-ins with.
#pragma once
#ifdef __cplusplus
extern "C" {
#endif

typedef struct vst3_plugin vst3_plugin;

/// Called once for every audio plug-in class found in a module.
typedef void (*vst3_found)(void *context, const char *path, const char *uid, const char *name, const char *vendor, int instrument);

/// The folders VST3 plug-ins are installed in on this Mac, one per call.
void vst3_module_paths(void *context, void (*each)(void *context, const char *path));
/// Lists the plug-ins inside one .vst3 bundle. Answers how many it found, or -1 when the bundle could not be loaded.
int vst3_scan(const char *path, void *context, vst3_found found);

/// Opens one plug-in. `error` receives a short reason when it fails.
vst3_plugin *vst3_open(const char *path, const char *uid, double sample_rate, int max_frames, char *error, int error_size);
void vst3_close(vst3_plugin *plugin);
int vst3_is_instrument(vst3_plugin *plugin);
/// Sets the plug-in up again, for another sample rate. Answers 1 on success.
int vst3_prepare(vst3_plugin *plugin, double sample_rate, int max_frames);
void vst3_set_tempo(vst3_plugin *plugin, double bpm);

/// A note for the next block: `offset` samples in. Velocity 0 lets the note go. Audio thread.
void vst3_note(vst3_plugin *plugin, int note, int velocity, int offset);
/// The pitch wheel for the next block, -1...1 (as far as the instrument's own bend range goes). Audio thread.
/// Does nothing on an instrument that gives the wheel no parameter.
void vst3_bend(vst3_plugin *plugin, float bend, int offset);
/// One block. `in_l`/`in_r` may be null for an instrument. Answers 1 when the plug-in produced the block. Audio thread.
int vst3_process(vst3_plugin *plugin, const float *in_l, const float *in_r, float *out_l, float *out_r, int frames);

/// The plug-in's settings as one block of bytes; free it with vst3_free.
int vst3_get_state(vst3_plugin *plugin, void **data, int *size);
int vst3_set_state(vst3_plugin *plugin, const void *data, int size);
void vst3_free(void *data);

/// The plug-in's knobs, for a plain panel when it brings none of its own. Values run 0...1. Main thread.
int vst3_param_count(vst3_plugin *plugin);
/// Answers 1 when the parameter is one a person would turn (not hidden, not read-only).
int vst3_param_info(vst3_plugin *plugin, int index, unsigned int *id, char *name, int name_size);
double vst3_param_get(vst3_plugin *plugin, unsigned int id);
void vst3_param_set(vst3_plugin *plugin, unsigned int id, double value);
/// Called for every knob turned in the plug-in's own panel, on the thread it was turned on. Null ends it.
typedef void (*vst3_edited)(void *context, unsigned int id, double value);
void vst3_watch(vst3_plugin *plugin, void *context, vst3_edited told);
/// The value as the plug-in words it ("-6.0 dB").
void vst3_param_text(vst3_plugin *plugin, unsigned int id, char *text, int text_size);

/// Puts the plug-in's own panel inside an NSView. Answers 1 and the size it wants, or 0 when it has no panel.
int vst3_open_view(vst3_plugin *plugin, void *ns_view, int *width, int *height);
void vst3_close_view(vst3_plugin *plugin);

#ifdef __cplusplus
}
#endif
