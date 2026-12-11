#include <pebble.h>
#include <string.h>

enum { PAGES = 3, BLOCK_SIZE = 951, ROW_SIZE = 201, HEADER = 42 };
enum { TEXT_STANDARD, TEXT_LARGE, TEXT_EXTRA_LARGE, TEXT_SIZE_COUNT };
enum {
  PERSIST_TEXT_SIZE = 1, PERSIST_STARTUP_PAGE, PERSIST_TEXT_SIZE_TODO,
  PERSIST_TEXT_SIZE_SCHEDULE
};

typedef struct {
  char text[BLOCK_SIZE];
  int block, total, offset, height, status;
  time_t stamp;
} Page;

static Window *window;
static Layer *header, *content;
static Page pages[PAGES];
static int tab, target_block, startup_page;
static bool starting = true;
static int text_sizes[PAGES] = { TEXT_LARGE, TEXT_LARGE, TEXT_LARGE };
static bool pending, refresh, bottom, opened;
static uint32_t request_id;
static int retries, packets, expected, received;
static char incoming[BLOCK_SIZE];
static AppTimer *timer;
static const char *titles[] = {"Memo", "Todo", "Schedule"};
static const char *empty[] = {"No memos", "No todos", "No events"};

static void cancel_timer(void) {
  if (timer) app_timer_cancel(timer);
  timer = NULL;
}

static const char *status_label(int status) {
  switch (status) {
    case 1: return "Set folder on iPhone";
    case 2: return "Folder access denied";
    case 3: return "Folder not found";
    case 4: return "File read failed";
    case 5: return "Invalid text or size";
    case 6: return "Partial read";
    case 7: return "Invalid files skipped";
    case 8: return "Cached";
    case 9: return "Cached / read error";
    case 10: return "Cached / invalid text";
    case 11: return "Phone unavailable";
    default: return "";
  }
}

static int inset(void) {
  return PBL_IF_ROUND_ELSE(layer_get_bounds(window_get_root_layer(window)).size.w / 6, 5);
}

static GFont row_font(char type, int size) {
  static const char *const regular[] = {
    FONT_KEY_GOTHIC_18, FONT_KEY_GOTHIC_24, FONT_KEY_GOTHIC_28
  };
  static const char *const bold[] = {
    FONT_KEY_GOTHIC_18_BOLD, FONT_KEY_GOTHIC_24_BOLD, FONT_KEY_GOTHIC_28_BOLD
  };
  static const char *const secondary[] = {
    FONT_KEY_GOTHIC_14, FONT_KEY_GOTHIC_18, FONT_KEY_GOTHIC_24
  };
  if (type == 'B' || type == 'E') return fonts_get_system_font(bold[size]);
  if (type == 'M' || type == 'C') return fonts_get_system_font(secondary[size]);
  return fonts_get_system_font(regular[size]);
}

static int rows(Page *page, int width, int viewport, GContext *ctx) {
  char row[ROW_SIZE];
  int y = 0;
  int left = inset();
  for (const char *line = page->text; *line;) {
    const char *end = strchr(line, '\n');
    if (!end || end - line < 1 || end - line > ROW_SIZE) break;
    char style = *line++;
    size_t length = end - line;
    memcpy(row, line, length);
    row[length] = 0;
    line = end + 1;
    int center_offset = ctx && page->height < viewport
        ? (viewport - page->height) / 2 : 0;
    int draw_y = y - page->offset + center_offset;
    if (ctx && draw_y >= viewport) break;
    if (style == 'S') {
      if (ctx && draw_y >= 0 && draw_y < viewport)
        graphics_draw_line(ctx, GPoint(left, draw_y + 3), GPoint(left + width - 1, draw_y + 3));
      y += 8;
      continue;
    }
    GFont font = row_font(style, text_sizes[page - pages]);
    int height = graphics_text_layout_get_content_size(
        length ? row : "A", font, GRect(0, 0, width, 4096),
        GTextOverflowModeWordWrap, GTextAlignmentLeft).h + 2;
    if (!length) height = (height + 1) / 2;
    if (ctx && length && draw_y + height > 0 && draw_y < viewport) {
      graphics_context_set_text_color(ctx, style == 'E'
          ? PBL_IF_COLOR_ELSE(GColorDarkCandyAppleRed, GColorBlack) : GColorBlack);
      graphics_draw_text(ctx, row, font, GRect(left, draw_y, width, height),
          GTextOverflowModeWordWrap, GTextAlignmentLeft, NULL);
    }
    y += height;
  }
  return y;
}

static void draw_header(Layer *layer, GContext *ctx) {
  GRect bounds = layer_get_bounds(layer);
  int width = bounds.size.w, left = inset();
  Page *page = &pages[tab];
  char line[48];
  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, bounds, 0, GCornerNone);
  graphics_context_set_text_color(ctx, GColorWhite);
  graphics_draw_text(ctx, titles[tab], fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD), GRect(left, 1, width - 2 * left, 23),
      GTextOverflowModeTrailingEllipsis, GTextAlignmentCenter, NULL);
  if (pending) {
    snprintf(line, sizeof(line), "Loading...");
  } else if (page->stamp && page->status) {
    char date[20];
    strftime(date, sizeof(date), "%m/%d %H:%M", localtime(&page->stamp));
    snprintf(line, sizeof(line), "%s %s", page->status == 11 || page->status >= 8 ? "Cache" :
        page->status == 7 ? "Invalid files" : "Partial", date);
  } else if (page->total) {
    snprintf(line, sizeof(line), "%d / %d", page->block + 1, page->total);
  } else {
    line[0] = 0;
  }
  graphics_draw_text(ctx, line, fonts_get_system_font(FONT_KEY_GOTHIC_14),
      GRect(left, 22, width - 2 * left, 18),
      GTextOverflowModeTrailingEllipsis, GTextAlignmentCenter, NULL);
}

static void draw_body(Layer *layer, GContext *ctx) {
  GRect bounds = layer_get_bounds(layer);
  Page *page = &pages[tab];
  if (*page->text) {
    graphics_context_set_stroke_color(ctx, GColorBlack);
    rows(page, bounds.size.w - 2 * inset(), bounds.size.h, ctx);
  } else if (!pending) {
    graphics_context_set_text_color(ctx, GColorBlack);
    graphics_draw_text(ctx, !page->stamp && page->status
        ? status_label(page->status) : empty[tab], row_font('N', text_sizes[tab]),
        GRect(inset(), 4, bounds.size.w - 2 * inset(), bounds.size.h - 8),
        GTextOverflowModeWordWrap, GTextAlignmentCenter, NULL);
  }
}

static void redraw(void) {
  layer_mark_dirty(header);
  layer_mark_dirty(content);
}

static int max_offset(const Page *page) {
  int max = page->height - layer_get_bounds(content).size.h;
  return max > 0 ? max : 0;
}

static int measure_page(Page *page) {
  GRect bounds = layer_get_bounds(content);
  return rows(page, bounds.size.w - 2 * inset(), bounds.size.h, NULL);
}

static bool valid_text_size(int size) {
  return size >= TEXT_STANDARD && size < TEXT_SIZE_COUNT;
}

static void apply_text_sizes(const int *sizes) {
  bool changed = false;
  const int keys[PAGES] = {
    PERSIST_TEXT_SIZE, PERSIST_TEXT_SIZE_TODO, PERSIST_TEXT_SIZE_SCHEDULE
  };
  for (int i = 0; i < PAGES; ++i) {
    if (!valid_text_size(sizes[i]) || sizes[i] == text_sizes[i]) continue;
    text_sizes[i] = sizes[i];
    persist_write_int(keys[i], text_sizes[i]);
    changed = true;
  }
  if (changed) {
    for (int i = 0; i < PAGES; ++i) {
      Page *page = &pages[i];
      int old_max = max_offset(page);
      page->height = measure_page(page);
      page->offset = old_max ? page->offset * max_offset(page) / old_max : 0;
    }
  }
  redraw();
}

static void transmit(void);

static void timeout(void *context) {
  timer = NULL;
  if (!pending) return;
  if (retries-- > 0) {
    transmit();
    return;
  }
  pending = false;
  pages[tab].status = 11;
  redraw();
}

static void arm_timeout(uint32_t milliseconds) {
  cancel_timer();
  timer = app_timer_register(milliseconds, timeout, NULL);
}

static void transmit(void) {
  received = expected = packets = 0;
  request_id++;
  DictionaryIterator *message;
  if (opened && app_message_outbox_begin(&message) == APP_MSG_OK) {
    dict_write_uint32(message, MESSAGE_KEY_Request, request_id);
    dict_write_int32(message, MESSAGE_KEY_Page, tab);
    dict_write_int32(message, MESSAGE_KEY_Block, target_block);
    dict_write_int32(message, MESSAGE_KEY_Refresh, refresh);
    if (app_message_outbox_send() == APP_MSG_OK) {
      arm_timeout(35000);
      return;
    }
  }
  arm_timeout(1250);
}

static void fetch(int block, bool force, bool from_bottom) {
  target_block = block;
  refresh = force;
  bottom = from_bottom;
  retries = 1;
  pending = true;
  transmit();
  redraw();
}

static void outbox_failed(DictionaryIterator *iterator, AppMessageResult reason, void *context) {
  if (!pending) return;
  Tuple *id = dict_find(iterator, MESSAGE_KEY_Request);
  if (id && id->value->uint32 == request_id) arm_timeout(1250);
}

static bool number(DictionaryIterator *message, uint32_t key, int *result) {
  Tuple *field = dict_find(message, key);
  if (!field || (field->type != TUPLE_INT && field->type != TUPLE_UINT) || field->length != 4)
    return false;
  *result = field->value->int32;
  return true;
}

static void inbox(DictionaryIterator *message, void *context) {
  int sizes[PAGES];
  bool has_sizes =
      number(message, MESSAGE_KEY_TextSizeMemo, &sizes[0]) &&
      number(message, MESSAGE_KEY_TextSizeTodo, &sizes[1]) &&
      number(message, MESSAGE_KEY_TextSizeSchedule, &sizes[2]);
  if (has_sizes) apply_text_sizes(sizes);
  if (dict_find(message, MESSAGE_KEY_Reset)) {
    memset(pages, 0, sizeof(pages));
    fetch(0, true, false);
    return;
  }
  bool hello = dict_find(message, MESSAGE_KEY_Hello) != NULL;
  int preferred;
  if (number(message, MESSAGE_KEY_StartupPage, &preferred) && preferred >= 0 && preferred < PAGES) {
    int request;
    bool reply = number(message, MESSAGE_KEY_Request, &request);
    if (reply && (!pending || (uint32_t)request != request_id)) return;
    if (preferred != startup_page) {
      startup_page = preferred;
      persist_write_int(PERSIST_STARTUP_PAGE, preferred);
    }
    bool switch_page = starting && (hello || reply) && tab != preferred;
    starting = false;
    if (switch_page) {
      tab = preferred;
      fetch(0, true, false);
      return;
    }
  }
  if (hello) {
    fetch(pages[tab].block, true, false);
    return;
  }
  int id, page, block, packet, count, total, status, stamp;
  if (!pending || !number(message, MESSAGE_KEY_Request, &id) || (uint32_t)id != request_id ||
      !number(message, MESSAGE_KEY_Status, &status)) return;
  if (status == 12 && !packets) {
    arm_timeout(35000);
    return;
  }
  if (
      !number(message, MESSAGE_KEY_Page, &page) || page != tab ||
      !number(message, MESSAGE_KEY_Block, &block) || block < 0 || block > target_block ||
      !number(message, MESSAGE_KEY_Packet, &packet) || packet != packets ||
      !number(message, MESSAGE_KEY_Count, &count) || count < 1 || count > 12 || packet >= count ||
      (packets && count != expected) ||
      !number(message, MESSAGE_KEY_Total, &total) || total < 0 || block >= (total > 0 ? total : 1) ||
      status < 0 || status > 10 ||
      !number(message, MESSAGE_KEY_Stamp, &stamp)) return;
  Tuple *data = dict_find(message, MESSAGE_KEY_Payload);
  if (!data || data->type != TUPLE_CSTRING || data->length < 1 ||
      data->length > 113 || received + data->length > BLOCK_SIZE) return;
  memcpy(incoming + received, data->value->cstring, data->length);
  if (incoming[received + data->length - 1] != 0) return;
  received += data->length - 1;
  expected = count;
  if (++packets < expected) {
    arm_timeout(4000);
    return;
  }
  pending = false;
  cancel_timer();
  if (has_sizes) apply_text_sizes(sizes);
  if (status >= 1 && status <= 3) memset(pages, 0, sizeof(pages));
  Page *current = &pages[tab];
  current->status = status;
  if (stamp || (status != 4 && status != 5)) {
    int previous_offset = block == current->block && !refresh ? current->offset : 0;
    current->stamp = (time_t)(uint32_t)stamp;
    current->block = block;
    current->total = total;
    memcpy(current->text, incoming, received + 1);
    current->height = measure_page(current);
    int max = max_offset(current);
    current->offset = bottom || previous_offset > max ? max : previous_offset;
  } else if (current->stamp) {
    current->status += 5;
  }
  redraw();
}

static void scroll(int direction) {
  starting = false;
  Page *page = &pages[tab];
  int max = max_offset(page);
  if (direction > 0 && page->offset < max) {
    page->offset += 25;
    if (page->offset > max) page->offset = max;
  } else if (direction < 0 && page->offset) {
    page->offset -= 25;
    if (page->offset < 0) page->offset = 0;
  } else if (!pending && page->block + direction >= 0 && page->block + direction < page->total) {
    fetch(page->block + direction, false, direction < 0);
  }
  redraw();
}

static void up(ClickRecognizerRef ref, void *ctx) { scroll(-1); }
static void down(ClickRecognizerRef ref, void *ctx) { scroll(1); }

static void next(ClickRecognizerRef ref, void *ctx) {
  starting = false;
  tab = (tab + 1) % PAGES;
  fetch(pages[tab].block, false, false);
}

static void reload_data(ClickRecognizerRef ref, void *ctx) { starting = false; fetch(0, true, false); }

static void clicks(void *context) {
  window_single_repeating_click_subscribe(BUTTON_ID_UP, 120, up);
  window_single_repeating_click_subscribe(BUTTON_ID_DOWN, 120, down);
  window_single_click_subscribe(BUTTON_ID_SELECT, next);
  window_long_click_subscribe(BUTTON_ID_SELECT, 600, reload_data, NULL);
}

int main(void) {
  int old_size = persist_exists(PERSIST_TEXT_SIZE) ? persist_read_int(PERSIST_TEXT_SIZE) : TEXT_LARGE;
  const int size_keys[PAGES] = {
    PERSIST_TEXT_SIZE, PERSIST_TEXT_SIZE_TODO, PERSIST_TEXT_SIZE_SCHEDULE
  };
  for (int i = 0; i < PAGES; ++i) {
    int size = persist_exists(size_keys[i]) ? persist_read_int(size_keys[i]) : old_size;
    if (valid_text_size(size)) text_sizes[i] = size;
  }
  int preferred = persist_read_int(PERSIST_STARTUP_PAGE);
  if (preferred >= 0 && preferred < PAGES) tab = startup_page = preferred;
  window = window_create();
  window_set_background_color(window, GColorWhite);
  window_set_click_config_provider(window, clicks);
  Layer *root = window_get_root_layer(window);
  GRect bounds = layer_get_bounds(root);
  int header_top = PBL_IF_ROUND_ELSE(bounds.size.h * 9 / 100, 0);
  int round_body_top = bounds.size.h * 25 / 100;
  int header_bottom = header_top + HEADER + 4;
  if (round_body_top < header_bottom) round_body_top = header_bottom;
  int body_top = PBL_IF_ROUND_ELSE(round_body_top, HEADER);
  int body_bottom = PBL_IF_ROUND_ELSE(bounds.size.h * 86 / 100,
      bounds.size.h - HEADER);
  header = layer_create(GRect(0, header_top, bounds.size.w, HEADER));
  content = layer_create(GRect(0, body_top, bounds.size.w, body_bottom - body_top));
  layer_set_clips(content, true);
  layer_set_update_proc(header, draw_header);
  layer_set_update_proc(content, draw_body);
  layer_add_child(root, header);
  layer_add_child(root, content);
  app_message_register_inbox_received(inbox);
  app_message_register_outbox_failed(outbox_failed);
  opened = app_message_open(256, 96) == APP_MSG_OK;
  window_stack_push(window, true);
  fetch(0, true, false);
  app_event_loop();
  cancel_timer();
  app_message_deregister_callbacks();
  layer_destroy(content);
  layer_destroy(header);
  window_destroy(window);
}
