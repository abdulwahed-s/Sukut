#ifndef SUKUT_FILTER_H
#define SUKUT_FILTER_H
// Sukut's separation engine as a small C interface for Swift.
//
// Audio is 48 kHz, 16-bit, interleaved stereo. One filter handles one stream.
// Use a filter from one thread or queue at a time. Nothing is saved or logged.
//
// The engine looks 12 ms ahead, so output arrives later than its input. The
// first output frame always matches the first input frame after a reset.
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SukutFilter SukutFilter;

// `folder` holds separator.tflite, window_576_q15.bin and window_960_q15.bin.
// Returns NULL on failure and writes the reason to `error`.
SukutFilter* sukut_filter_create(const char* folder, char* error, size_t error_size);
void sukut_filter_destroy(SukutFilter* filter);

// Levels in decibels from -100 (mute) to +10. Music Filter is 0, -100, 0.
// Strict is 0, -100, -100. Custom Mix is 0, -100, background.
void sukut_filter_set_mix(SukutFilter* filter, int voice_db, int music_db, int background_db);

// 0 is off. 1 to 3 use less processor time and lower quality, for slow phones.
void sukut_filter_set_cpu_saving(SukutFilter* filter, int level);

// Forget the previous sound. Call after a jump or when a new video starts.
void sukut_filter_reset(SukutFilter* filter);

// Room needed in `output` for a call with this many input frames.
int sukut_filter_room(int input_frames);

// Returns the number of frames written, or -1 on failure.
int sukut_filter_process(SukutFilter* filter, const int16_t* input, int frames, int16_t* output, int room);

// End of the stream. Returns the remaining frames, then resets the filter.
int sukut_filter_finish(SukutFilter* filter, int16_t* output, int room);

// Average milliseconds of work for each 20 ms of sound since creation.
double sukut_filter_average_ms(const SukutFilter* filter);

#ifdef __cplusplus
}
#endif

#ifdef __OBJC__  // Swift sees both parts through this header
#import "VideoFilter.h"
#ifdef SUKUT_CHECKS
#import "VideoCheck.h"
#endif
#endif
#endif
