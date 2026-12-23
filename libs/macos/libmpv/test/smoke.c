// Plays each file through the packaged libmpv without a window, sound or
// hardware decoder, and says how many frames came out. For a slice this Mac
// cannot show a picture with (see .github/workflows/libmpv-macos.yml).
//
// usage: smoke <file or URL>...
#include <Mpv/client.h>
#include <stdio.h>
#include <string.h>

static int play(const char *file) {
  mpv_handle *mpv = mpv_create();
  if (!mpv) return 1;
  mpv_set_option_string(mpv, "vo", "null");
  mpv_set_option_string(mpv, "ao", "null");
  mpv_set_option_string(mpv, "hwdec", "no");
  mpv_set_option_string(mpv, "untimed", "yes");
  mpv_set_option_string(mpv, "framedrop", "no");
  mpv_request_log_messages(mpv, "warn");
  if (mpv_initialize(mpv) < 0) return 1;
  const char *load[] = {"loadfile", file, NULL};
  mpv_command(mpv, load);
  int errors = 0, ended = 0;
  int64_t frames = 0;
  char codec[128] = "none";
  while (!ended) {
    mpv_event *event = mpv_wait_event(mpv, 60);
    if (event->event_id == MPV_EVENT_NONE || event->event_id == MPV_EVENT_SHUTDOWN) break;
    if (event->event_id == MPV_EVENT_LOG_MESSAGE) {
      mpv_event_log_message *line = event->data;
      fprintf(stderr, "[%s] %s: %s", line->level, line->prefix, line->text);
      if (line->log_level <= MPV_LOG_LEVEL_ERROR) errors++;
    }
    int64_t now;
    if (mpv_get_property(mpv, "estimated-frame-number", MPV_FORMAT_INT64, &now) >= 0 && now > frames) frames = now;
    if (event->event_id == MPV_EVENT_PLAYBACK_RESTART) {
      char *name = mpv_get_property_string(mpv, "video-codec");
      if (name) snprintf(codec, sizeof codec, "%s", name);
      mpv_free(name);
      mpv_observe_property(mpv, 0, "estimated-frame-number", MPV_FORMAT_INT64);
    }
    if (event->event_id == MPV_EVENT_END_FILE) {
      mpv_event_end_file *end = event->data;
      ended = end->reason == MPV_END_FILE_REASON_EOF ? 1 : -1;
    }
  }
  printf("%s: %s, codec %s, %lld frames, %d errors\n", file, ended == 1 ? "played" : "FAILED", codec, (long long)frames, errors);
  mpv_terminate_destroy(mpv);
  return ended == 1 && strcmp(codec, "none") && errors == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
  int failed = 0;
  for (int i = 1; i < argc; i++) failed += play(argv[i]);
  return failed || argc < 2;
}
