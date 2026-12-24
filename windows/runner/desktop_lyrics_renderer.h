#ifndef RUNNER_DESKTOP_LYRICS_RENDERER_H_
#define RUNNER_DESKTOP_LYRICS_RENDERER_H_

#include <d2d1.h>
#include <dwrite.h>
#include <windows.h>
#include <wrl/client.h>

#include <cstdint>
#include <string>
#include <vector>

enum class DesktopLyricsAlignment {
  kLeft,
  kCenter,
  kRight,
};

struct DesktopLyricsData {
  std::wstring title;
  std::wstring artist;
  std::wstring text;
  std::wstring subtitle;
  std::wstring font;
  std::vector<int32_t> word_ends;
  std::vector<int32_t> word_starts;
  std::vector<int32_t> word_stops;
  int32_t position_ms = -1;
  int32_t line_start_ms = 0;
  int32_t line_end_ms = 0;
  int32_t line_key = -1;
  int32_t next_line_key = -1;
  double progress = 0;
  int size = 34;
  uint32_t top = 0;
  uint32_t bottom = 0;
  DesktopLyricsAlignment alignment = DesktopLyricsAlignment::kLeft;
  bool stroke = true;
  bool clear_cover = false;
  bool two_lines = true;
  bool preview = false;
  bool advance = false;
  bool switched = false;
  bool has_lyrics = false;
  bool locked = false;
  bool playing = false;
  bool can_play = false;
  bool previous = false;
  bool next = false;
};

enum class DesktopLyricsTransition {
  kNone,
  kSwitch,
  kAdvanceTranslation,
  kAdvancePromote,
};

struct DesktopLyricsFrame {
  DesktopLyricsTransition transition = DesktopLyricsTransition::kNone;
  double clock_ms = 0;
  float line_elapsed_ms = 1000.0f;
  float dt_ms = 10.0f;
  float controls = 0;
  float unlock = 0;
  float advance = 1;
  float cover = 1;
  int hot = -1;
  bool editing = false;
};

// The DIB is the window's premultiplied BGRA surface. DirectWrite shapes each
// line once into an isolated-glyph atlas with unclipped round vector outlines,
// leaving only subpixel atlas draws and a D2D gradient mask on the frame path.
class DesktopLyricsRenderer {
 public:
  DesktopLyricsRenderer() = default;
  ~DesktopLyricsRenderer();
  DesktopLyricsRenderer(const DesktopLyricsRenderer&) = delete;
  DesktopLyricsRenderer& operator=(const DesktopLyricsRenderer&) = delete;

  bool Layout(const DesktopLyricsData& data, float scale, int width,
              bool animate = false);
  bool Paint(const DesktopLyricsData& data, const DesktopLyricsFrame& frame);
  void SetCover(int width, int height, std::vector<uint8_t> rgba);
  HDC dc() const { return dc_; }
  SIZE size() const { return size_; }
  bool needs_progress() const;
  bool has_active_motion(double clock_ms) const;
  bool has_cover() const { return cover_ != nullptr; }
  int ButtonAt(POINT point, bool editing) const;

  enum Button {
    kStyle,
    kPrevious,
    kPlay,
    kNext,
    kLock,
    kClose,
    kSmaller,
    kLarger,
    kColor,
    kAlign,
    kStroke,
    kButtons,
  };
  RECT ButtonRect(int index, bool editing = false) const;
  static bool ButtonEnabled(const DesktopLyricsData& data, int index);

 private:
  template <typename T>
  using ComPtr = Microsoft::WRL::ComPtr<T>;

  struct Line {
    struct Glyph {
      float advance_left = 0;
      float advance_right = 0;
      float center = 0;
      float draw_x = 0;
      float draw_y = 0;
      D2D1_RECT_F atlas_rect = {};
    };

    struct WordSpan {
      float left = 0;
      float right = 0;
      int32_t start_ms = 0;
      int32_t end_ms = 0;
    };

    ComPtr<IDWriteTextLayout> layout;
    ComPtr<ID2D1Bitmap> normal;
    ComPtr<ID2D1Bitmap> sung;
    ComPtr<ID2D1Bitmap> normal_atlas;
    ComPtr<ID2D1Bitmap> sung_atlas;
    float width = 0;
    float height = 0;
    float baseline = 0;
    float fit = 1;
    float base_alpha = 1;
    bool monochrome_sweep = true;
    bool is_preview = false;
    int32_t line_start_ms = 0;
    int32_t line_end_ms = 0;
    std::vector<float> edges;
    std::vector<WordSpan> words;
    std::vector<Glyph> glyphs;

    // Last painted state for seamless mid-flight interruption and scroll.
    mutable float smoothed_scroll = 0;
    mutable bool scroll_initialized = false;
    mutable bool scroll_settling = false;
    mutable float painted_baseline = 0;
    mutable float painted_scale = 1;
    mutable float painted_opacity = 0;
  };

  struct SweepState {
    float cursor_left = 0;
    float flat_cursor = 0;
    bool active = false;
    bool completed = false;
  };

  bool Init();
  bool Resize(int width, int height);
  bool Measure(Line& line, const std::wstring& text, const wchar_t* font,
               float size);
  bool RasterizeLine(Line& line, const DesktopLyricsData& data, bool primary);
  bool BuildGlyphAtlas(Line& line, const DesktopLyricsData& data);
  SweepState ComputeSweep(const Line& line, double clock_ms,
                          double progress) const;
  float UpdateScroll(const Line& line, float cursor_x, float dt_ms,
                     bool snap) const;
  float RiseAt(const Line& line, float flat_center, float flat_cursor,
               float engage) const;
  float LineOriginX(const Line& line, float available) const;
  void DrawLine(const Line& line, float baseline, float scale_factor,
                float opacity, double clock_ms, double progress, float engage,
                float dt_ms, bool snap_scroll);
  bool LayoutToolbar(const DesktopLyricsData& data);
  void DrawToolbar(const DesktopLyricsData& data,
                   const DesktopLyricsFrame& frame);
  void DrawButton(int index, const DesktopLyricsData& data, bool editing,
                  bool hot, float opacity);

  HDC dc_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ original_ = nullptr;
  SIZE size_ = {};
  float scale_ = 1;
  float padding_ = 0;
  float lift_ = 0;
  float lift_range_ = 0;
  float feather_ = 0;
  float clip_top_ = 0;
  float clip_bottom_ = 0;
  float primary_y_ = 0;
  float secondary_y_ = 0;
  DesktopLyricsAlignment alignment_ = DesktopLyricsAlignment::kLeft;
  Line main_;
  Line sub_;
  Line last_main_;
  Line last_sub_;
  bool last_interrupted_ = false;
  double last_clock_ms_ = 0;
  double last_progress_ = 0;
  float last_engage_ = 1;
  double clock_ms_ = 0;
  double progress_ = 0;
  float engage_ = 1;
  ComPtr<IDWriteFactory> write_;
  ComPtr<ID2D1DCRenderTarget> target_;
  ComPtr<ID2D1SolidColorBrush> brush_;
  float header_scale_ = 1;
  float icon_scale_ = 1;
  ComPtr<IDWriteTextLayout> title_;
  ComPtr<IDWriteTextLayout> artist_;
  ComPtr<IDWriteTextFormat> edit_font_;
  ComPtr<ID2D1BitmapBrush> cover_;
  ComPtr<ID2D1BitmapBrush> last_cover_;
  ComPtr<ID2D1PathGeometry> triangle_;
  ComPtr<ID2D1PathGeometry> lock_shackle_closed_;
  ComPtr<ID2D1PathGeometry> lock_shackle_open_;
  ComPtr<ID2D1RoundedRectangleGeometry> lock_body_;
  ComPtr<ID2D1StrokeStyle> lock_stroke_;
  ComPtr<ID2D1StrokeStyle> glyph_stroke_;
};

#endif  // RUNNER_DESKTOP_LYRICS_RENDERER_H_
