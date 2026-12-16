#include "CMpv.h"

#include <mpv/client.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
  PROPERTY_TIME_POSITION = 1,
  PROPERTY_DURATION,
  PROPERTY_PAUSE,
  PROPERTY_BUFFERING,
  PROPERTY_IDLE,
};

struct CodaMPV {
  mpv_handle *handle;
  CodaMPVEvent snapshot;
};

static void observe(CodaMPV *engine, uint64_t identifier, const char *name, mpv_format format) {
  mpv_observe_property(engine->handle, identifier, name, format);
}

static void playlist_command(CodaMPV *engine, const char *arguments[]) {
  // Playlist IDs are assigned when the command completes; media loading remains asynchronous.
  mpv_command(engine->handle, arguments);
}

static int64_t playlist_entry_id(CodaMPV *engine, int index) {
  char property[80];
  snprintf(property, sizeof(property), "playlist/%d/id", index);
  int64_t identifier = -1;
  if (mpv_get_property(engine->handle, property, MPV_FORMAT_INT64, &identifier) < 0)
    return -1;
  return identifier;
}

static CodaMPVPlaylistState playlist_state(CodaMPV *engine) {
  CodaMPVPlaylistState state = {
    .current_entry_id = playlist_entry_id(engine, 0),
    .next_entry_id = playlist_entry_id(engine, 1),
  };
  return state;
}

static void set_flag(CodaMPV *engine, const char *name, bool value) {
  int flag = value ? 1 : 0;
  mpv_set_property_async(engine->handle, 0, name, MPV_FORMAT_FLAG, &flag);
}

static void set_flag_synchronously(CodaMPV *engine, const char *name, bool value) {
  int flag = value ? 1 : 0;
  mpv_set_property(engine->handle, name, MPV_FORMAT_FLAG, &flag);
}

static void set_double(CodaMPV *engine, const char *name, double value) {
  mpv_set_property_async(engine->handle, 0, name, MPV_FORMAT_DOUBLE, &value);
}

CodaMPV *coda_mpv_create(void) {
  CodaMPV *engine = calloc(1, sizeof(CodaMPV));
  if (!engine)
    return NULL;

  engine->handle = mpv_create();
  if (!engine->handle) {
    free(engine);
    return NULL;
  }

  // Without one of these Coda would not be safe to use, so it does not start (REQ-SRV-6, REQ-PRIV-1).
  const char *required[][2] = {
    {"config", "no"},
    // mpv's default accepts any certificate, and the stream's address carries the login.
    {"tls-verify", "yes"},
    // A "song" that is really a playlist must not send mpv to other servers.
    {"access-references", "no"},
  };
  for (size_t index = 0; index < sizeof(required) / sizeof(required[0]); index++) {
    if (mpv_set_option_string(engine->handle, required[index][0], required[index][1]) < 0) {
      mpv_terminate_destroy(engine->handle);
      free(engine);
      return NULL;
    }
  }

  const char *options[][2] = {
    {"load-scripts", "no"},
    {"video", "no"},
    {"audio-display", "no"},
    {"terminal", "no"},
    {"input-default-bindings", "no"},
    {"input-vo-keyboard", "no"},
    {"ytdl", "no"},
    {"idle", "yes"},
    // Until something plays: the first report of `pause` reaches Coda after the first load, and a queue that was put
    // back paused would seem to play (REQ-QUEUE-5).
    {"pause", "yes"},
    {"ao", "coreaudio"},
    {"gapless-audio", "weak"},
    {"prefetch-playlist", "yes"},
    // Coda resolves API ReplayGain once per occurrence; mpv applies the constant gain.
    {"replaygain", "no"},
    {"replaygain-fallback", "0"},
    {"replaygain-preamp", "0"},
    {"volume-gain-min", "-150"},
    {"volume-gain-max", "150"},
    {"network-timeout", "10"},
    // mpv skips stream probing for MP4 by default; without it FFmpeg does not
    // know the AAC frame size and cannot trim the encoder padding at track end.
    {"demuxer-lavf-probe-info", "yes"},
  };
  for (size_t index = 0; index < sizeof(options) / sizeof(options[0]); index++)
    mpv_set_option_string(engine->handle, options[index][0], options[index][1]);

  if (mpv_initialize(engine->handle) < 0) {
    mpv_terminate_destroy(engine->handle);
    free(engine);
    return NULL;
  }

  observe(engine, PROPERTY_TIME_POSITION, "time-pos", MPV_FORMAT_DOUBLE);
  observe(engine, PROPERTY_DURATION, "duration", MPV_FORMAT_DOUBLE);
  observe(engine, PROPERTY_PAUSE, "pause", MPV_FORMAT_FLAG);
  observe(engine, PROPERTY_BUFFERING, "paused-for-cache", MPV_FORMAT_FLAG);
  observe(engine, PROPERTY_IDLE, "idle-active", MPV_FORMAT_FLAG);
  return engine;
}

void coda_mpv_set_wakeup_callback(
  CodaMPV *engine,
  CodaMPVWakeupCallback callback,
  void *context
) {
  if (engine)
    mpv_set_wakeup_callback(engine->handle, callback, context);
}

bool coda_mpv_next_event(CodaMPV *engine, CodaMPVEvent *output) {
  if (!engine || !output)
    return false;

  mpv_event *event = mpv_wait_event(engine->handle, 0);
  if (!event || event->event_id == MPV_EVENT_NONE)
    return false;

  *output = engine->snapshot;
  switch (event->event_id) {
  case MPV_EVENT_START_FILE: {
    mpv_event_start_file *start = event->data;
    output->playlist_entry_id = start ? start->playlist_entry_id : 0;
    output->type = CODA_MPV_EVENT_START_FILE;
    return true;
  }
  case MPV_EVENT_END_FILE: {
    mpv_event_end_file *end = event->data;
    output->playlist_entry_id = end ? end->playlist_entry_id : 0;
    output->type = end && end->reason == MPV_END_FILE_REASON_ERROR
      ? CODA_MPV_EVENT_END_FILE_ERROR
      : CODA_MPV_EVENT_END_FILE_EOF;
    return true;
  }
  case MPV_EVENT_PLAYBACK_RESTART:
    output->type = CODA_MPV_EVENT_PLAYBACK_READY;
    return true;
  case MPV_EVENT_SHUTDOWN:
    output->type = CODA_MPV_EVENT_SHUTDOWN;
    return true;
  case MPV_EVENT_PROPERTY_CHANGE: {
    mpv_event_property *property = event->data;
    if (!property)
      return true;
    if (!property->data) {
      // The ended file's length must not pass for the next file's.
      if (event->reply_userdata == PROPERTY_DURATION)
        engine->snapshot.duration = 0;
      return true;
    }
    switch (event->reply_userdata) {
    case PROPERTY_TIME_POSITION:
      engine->snapshot.position = *(double *)property->data;
      break;
    case PROPERTY_DURATION:
      engine->snapshot.duration = *(double *)property->data;
      break;
    case PROPERTY_PAUSE:
      engine->snapshot.is_playing = !*(int *)property->data;
      break;
    case PROPERTY_BUFFERING:
      engine->snapshot.is_buffering = *(int *)property->data;
      break;
    case PROPERTY_IDLE:
      engine->snapshot.is_idle = *(int *)property->data;
      *output = engine->snapshot;
      output->type = CODA_MPV_EVENT_IDLE_CHANGED;
      return true;
    default:
      return true;
    }
    *output = engine->snapshot;
    output->type = CODA_MPV_EVENT_SNAPSHOT;
    return true;
  }
  default:
    return true;
  }
}

static void load_with_gain(CodaMPV *engine, const char *url, const char *mode,
                           double position, double gain_db) {
  char options[160];
  // Per-file options are applied inside mpv before audio initialization, including prefetch.
  // A start from the beginning omits `start`: an explicit initial seek to zero
  // drops the first Vorbis samples of HTTP streams and breaks gapless playback.
  if (position > 0)
    snprintf(options, sizeof(options), "start=%.9f,volume-gain=%.9f", position, gain_db);
  else
    snprintf(options, sizeof(options), "volume-gain=%.9f", gain_db);
  const char *load[] = {"loadfile", url, mode, "-1", options, NULL};
  playlist_command(engine, load);
}

CodaMPVPlaylistState coda_mpv_load(
  CodaMPV *engine,
  const char *current_url,
  const char *next_url,
  double position,
  bool autoplay,
  double current_gain_db,
  double next_gain_db
) {
  if (!engine || !current_url)
    return (CodaMPVPlaylistState){.current_entry_id = -1, .next_entry_id = -1};

  // Apply the initial pause state before loading so mpv cannot begin decoding
  // with the previous item's state. A nonzero resume position uses the per-file
  // `start` option, mpv's native initial-seek path, which completes before
  // playback begins.
  set_flag_synchronously(engine, "pause", !autoplay);
  // Property changes are only reported when values change, so a value cached
  // from the previous file could otherwise be re-emitted with the next event.
  engine->snapshot.position = position;
  engine->snapshot.duration = 0;
  load_with_gain(engine, current_url, "replace", position, current_gain_db);
  if (next_url) {
    load_with_gain(engine, next_url, "append", 0, next_gain_db);
  }
  return playlist_state(engine);
}

CodaMPVPlaylistState coda_mpv_update_next(CodaMPV *engine, const char *next_url, double gain_db) {
  if (!engine)
    return (CodaMPVPlaylistState){.current_entry_id = -1, .next_entry_id = -1};
  const char *clear[] = {"playlist-clear", NULL};
  playlist_command(engine, clear);
  if (next_url) {
    load_with_gain(engine, next_url, "insert-next", 0, gain_db);
  }
  return playlist_state(engine);
}

void coda_mpv_set_paused(CodaMPV *engine, bool paused) {
  if (engine)
    set_flag(engine, "pause", paused);
}

void coda_mpv_seek(CodaMPV *engine, double position) {
  if (engine)
    set_double(engine, "time-pos", position);
}

void coda_mpv_stop(CodaMPV *engine) {
  if (!engine)
    return;
  const char *stop[] = {"stop", NULL};
  // Synchronous like loading, so a stop can never overtake or trail the load after it.
  playlist_command(engine, stop);
}

void coda_mpv_set_volume(CodaMPV *engine, double volume) {
  if (engine)
    set_double(engine, "volume", volume * 100.0);
}

void coda_mpv_set_muted(CodaMPV *engine, bool muted) {
  if (engine)
    set_flag(engine, "mute", muted);
}

void coda_mpv_set_replay_gain(CodaMPV *engine, double gain_db) {
  if (engine)
    mpv_set_property(engine->handle, "volume-gain", MPV_FORMAT_DOUBLE, &gain_db);
}
