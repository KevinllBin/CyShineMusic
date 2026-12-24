#include "desktop_lyrics_renderer.h"

#include <algorithm>
#include <cmath>
#include <utility>

namespace {
constexpr float kGutter = 8.0f;  // Unclipped room for round 2dp vector outline.
constexpr float kInset = 12.0f;
constexpr float kLyricScale = 1.12f;
constexpr float kSubScale = 0.78f;
constexpr float kLyricTop = 50.0f;  // 12dp top + 32dp bar + 6dp spacer.
constexpr float kUnsungAlpha = 0.30f;
constexpr float kPi = 3.14159265358979323846f;
constexpr float kMaxAtlasWidth = 2048.0f;

float SmoothStep(float value) {
  const float t = std::clamp(value, 0.0f, 1.0f);
  return t * t * (3.0f - 2.0f * t);
}

// Exact Compose FastOutSlowInEasing = CubicBezierEasing(0.4f, 0.0f, 0.2f, 1.0f).
float FastOutSlowIn(float value) {
  const float t = std::clamp(value, 0.0f, 1.0f);
  if (t <= 0.0f) return 0.0f;
  if (t >= 1.0f) return 1.0f;
  constexpr float kX1 = 0.4f;
  constexpr float kX2 = 0.2f;
  float u = t;
  for (int iter = 0; iter < 6; ++iter) {
    const float inv = 1.0f - u;
    const float x =
        3.0f * inv * inv * u * kX1 + 3.0f * inv * u * u * kX2 + u * u * u;
    const float dx = 3.0f * inv * inv * kX1 +
                     6.0f * inv * u * (kX2 - kX1) +
                     3.0f * u * u * (1.0f - kX2);
    if (dx <= 1e-6f) break;
    u = std::clamp(u - (x - t) / dx, 0.0f, 1.0f);
  }
  return u * u * (3.0f - 2.0f * u);
}

struct CollectedGlyph {
  Microsoft::WRL::ComPtr<IDWriteFontFace> font_face;
  float em_size = 0;
  UINT16 glyph_index = 0;
  float advance = 0;
  DWRITE_GLYPH_OFFSET offset = {};
  BOOL is_sideways = FALSE;
  float origin_x = 0;
  float origin_y = 0;
  float adv_left = 0;
  float adv_right = 0;
  float ink_left = 0;
  float ink_right = 0;
  bool whitespace = false;
};

class GlyphCollector final : public IDWriteTextRenderer {
 public:
  std::vector<CollectedGlyph> glyphs;
  bool has_inline_object = false;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) return E_POINTER;
    if (riid == __uuidof(IUnknown) ||
        riid == __uuidof(IDWritePixelSnapping) ||
        riid == __uuidof(IDWriteTextRenderer)) {
      *ppvObject = static_cast<IDWriteTextRenderer*>(this);
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
  ULONG STDMETHODCALLTYPE Release() override { return 1; }

  HRESULT STDMETHODCALLTYPE IsPixelSnappingDisabled(
      void*, BOOL* isDisabled) override {
    if (!isDisabled) return E_POINTER;
    *isDisabled = TRUE;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetCurrentTransform(
      void*, DWRITE_MATRIX* transform) override {
    if (!transform) return E_POINTER;
    *transform = {1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f};
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetPixelsPerDip(void*,
                                            FLOAT* pixelsPerDip) override {
    if (!pixelsPerDip) return E_POINTER;
    *pixelsPerDip = 1.0f;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DrawGlyphRun(
      void*, FLOAT baselineOriginX, FLOAT baselineOriginY,
      DWRITE_MEASURING_MODE, const DWRITE_GLYPH_RUN* run,
      const DWRITE_GLYPH_RUN_DESCRIPTION*, IUnknown*) override {
    if (!run || !run->fontFace || run->glyphCount == 0 || !run->glyphIndices)
      return S_OK;

    DWRITE_FONT_METRICS font_metrics = {};
    run->fontFace->GetMetrics(&font_metrics);
    const float du_to_dip =
        font_metrics.designUnitsPerEm > 0
            ? run->fontEmSize /
                  static_cast<float>(font_metrics.designUnitsPerEm)
            : 0.0f;
    const bool rtl = (run->bidiLevel & 1) != 0;
    float cursor_x = baselineOriginX;

    for (UINT32 i = 0; i < run->glyphCount; ++i) {
      const float adv = run->glyphAdvances ? run->glyphAdvances[i] : 0.0f;
      if (rtl) cursor_x -= adv;

      CollectedGlyph g;
      g.font_face = run->fontFace;
      g.em_size = run->fontEmSize;
      g.glyph_index = run->glyphIndices[i];
      g.advance = adv;
      if (run->glyphOffsets) {
        g.offset.advanceOffset = rtl ? -run->glyphOffsets[i].advanceOffset
                                     : run->glyphOffsets[i].advanceOffset;
        g.offset.ascenderOffset = run->glyphOffsets[i].ascenderOffset;
      }
      g.is_sideways = run->isSideways;
      g.origin_x = cursor_x;
      g.origin_y = baselineOriginY;
      g.adv_left = std::min(cursor_x, cursor_x + adv);
      g.adv_right = std::max(cursor_x, cursor_x + adv);
      g.ink_left = g.adv_left;
      g.ink_right = g.adv_right;

      DWRITE_GLYPH_METRICS gm = {};
      if (du_to_dip > 0.0f &&
          SUCCEEDED(run->fontFace->GetDesignGlyphMetrics(
              &g.glyph_index, 1, &gm, run->isSideways))) {
        const INT32 ink_w = static_cast<INT32>(gm.advanceWidth) -
                            gm.leftSideBearing - gm.rightSideBearing;
        const INT32 ink_h = static_cast<INT32>(gm.advanceHeight) -
                            gm.topSideBearing - gm.bottomSideBearing;
        if (ink_w <= 0 || ink_h <= 0) {
          g.whitespace = true;
        } else {
          const float gx = cursor_x + g.offset.advanceOffset;
          g.ink_left = std::min(
              g.adv_left, gx + gm.leftSideBearing * du_to_dip - 1.0f);
          g.ink_right = std::max(
              g.adv_right,
              gx + (static_cast<INT32>(gm.advanceWidth) - gm.rightSideBearing) *
                       du_to_dip +
                  1.0f);
        }
      } else if (adv <= 0.01f) {
        g.whitespace = true;
      }

      glyphs.push_back(std::move(g));
      if (!rtl) cursor_x += adv;
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DrawUnderline(void*, FLOAT, FLOAT,
                                          const DWRITE_UNDERLINE*,
                                          IUnknown*) override {
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DrawStrikethrough(void*, FLOAT, FLOAT,
                                              const DWRITE_STRIKETHROUGH*,
                                              IUnknown*) override {
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DrawInlineObject(void*, FLOAT, FLOAT,
                                             IDWriteInlineObject*, BOOL, BOOL,
                                             IUnknown*) override {
    has_inline_object = true;
    return S_OK;
  }
};

void DrawSingleGlyphWithOutline(ID2D1RenderTarget* canvas, ID2D1Factory* factory,
                                ID2D1StrokeStyle* stroke_style,
                                ID2D1SolidColorBrush* outline_brush,
                                ID2D1Brush* fill_brush,
                                const CollectedGlyph& glyph, float fit,
                                float origin_x, float origin_y,
                                float stroke_width) {
  const float em_size = glyph.em_size * fit;
  const FLOAT advance = glyph.advance * fit;
  const DWRITE_GLYPH_OFFSET offset = {glyph.offset.advanceOffset * fit,
                                      glyph.offset.ascenderOffset * fit};
  DWRITE_GLYPH_RUN single = {};
  single.fontFace = glyph.font_face.Get();
  single.fontEmSize = em_size;
  single.glyphCount = 1;
  single.glyphIndices = &glyph.glyph_index;
  single.glyphAdvances = &advance;
  single.glyphOffsets = &offset;
  single.isSideways = glyph.is_sideways;
  single.bidiLevel = 0;

  bool drew_vector_outline = false;
  if (factory && stroke_style && stroke_width > 0.0f) {
    Microsoft::WRL::ComPtr<ID2D1PathGeometry> path;
    Microsoft::WRL::ComPtr<ID2D1GeometrySink> sink;
    if (SUCCEEDED(factory->CreatePathGeometry(&path)) &&
        SUCCEEDED(path->Open(&sink))) {
      if (SUCCEEDED(glyph.font_face->GetGlyphRunOutline(
              em_size, &glyph.glyph_index, &advance, &offset, 1,
              glyph.is_sideways, FALSE, sink.Get())) &&
          SUCCEEDED(sink->Close())) {
        canvas->SetTransform(
            D2D1::Matrix3x2F::Translation(origin_x, origin_y));
        outline_brush->SetColor(D2D1::ColorF(0x000000, 0.80f));
        canvas->DrawGeometry(path.Get(), outline_brush, stroke_width,
                             stroke_style);
        canvas->SetTransform(D2D1::Matrix3x2F::Identity());
        drew_vector_outline = true;
      }
    }
  }

  if (!drew_vector_outline && stroke_width > 0.0f) {
    const float r = stroke_width * 0.5f;
    for (int y = -1; y <= 1; ++y) {
      for (int x = -1; x <= 1; ++x) {
        if (x == 0 && y == 0) continue;
        outline_brush->SetColor(
            D2D1::ColorF(0x000000, (x && y) ? 0.24f : 0.42f));
        canvas->DrawGlyphRun(
            D2D1::Point2F(origin_x + r * x, origin_y + r * y), &single,
            outline_brush, DWRITE_MEASURING_MODE_NATURAL);
      }
    }
  }

  canvas->DrawGlyphRun(D2D1::Point2F(origin_x, origin_y), &single, fill_brush,
                       DWRITE_MEASURING_MODE_NATURAL);
}
}  // namespace

DesktopLyricsRenderer::~DesktopLyricsRenderer() {
  if (original_) SelectObject(dc_, original_);
  if (bitmap_) DeleteObject(bitmap_);
  if (dc_) DeleteDC(dc_);
}

bool DesktopLyricsRenderer::Init() {
  if (target_ && brush_ && glyph_stroke_) return true;
  if (!dc_) dc_ = CreateCompatibleDC(nullptr);
  if (!dc_) return false;
  if (!write_ && FAILED(DWriteCreateFactory(
                     DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                     reinterpret_cast<IUnknown**>(write_.GetAddressOf())))) {
    return false;
  }
  ComPtr<ID2D1Factory> d2d;
  if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                               d2d.GetAddressOf())))
    return false;
  const auto properties = D2D1::RenderTargetProperties(
      D2D1_RENDER_TARGET_TYPE_SOFTWARE,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
                        D2D1_ALPHA_MODE_PREMULTIPLIED),
      96, 96);
  if (FAILED(d2d->CreateDCRenderTarget(&properties, &target_))) return false;
  target_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  if (!glyph_stroke_) {
    D2D1_STROKE_STYLE_PROPERTIES stroke_props = {};
    stroke_props.startCap = D2D1_CAP_STYLE_ROUND;
    stroke_props.endCap = D2D1_CAP_STYLE_ROUND;
    stroke_props.dashCap = D2D1_CAP_STYLE_ROUND;
    stroke_props.lineJoin = D2D1_LINE_JOIN_ROUND;
    stroke_props.miterLimit = 4.0f;
    stroke_props.dashStyle = D2D1_DASH_STYLE_SOLID;
    if (FAILED(d2d->CreateStrokeStyle(&stroke_props, nullptr, 0,
                                      &glyph_stroke_)))
      return false;
  }
  return SUCCEEDED(target_->CreateSolidColorBrush(
      D2D1::ColorF(D2D1::ColorF::White), &brush_));
}

bool DesktopLyricsRenderer::Resize(int width, int height) {
  if (width != size_.cx || height != size_.cy) {
    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    void* pixels = nullptr;
    HBITMAP next =
        CreateDIBSection(dc_, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (!next) return false;
    HGDIOBJ previous = SelectObject(dc_, next);
    if (!previous) {
      DeleteObject(next);
      return false;
    }
    if (!original_) original_ = previous;
    if (bitmap_) DeleteObject(bitmap_);
    bitmap_ = next;
    size_ = {width, height};
  }
  const RECT bounds = {0, 0, width, height};
  return SUCCEEDED(target_->BindDC(dc_, &bounds));
}

bool DesktopLyricsRenderer::Measure(Line& line, const std::wstring& text,
                                    const wchar_t* font, float size) {
  line = {};
  if (text.empty()) return true;
  ComPtr<IDWriteTextFormat> format;
  if (FAILED(write_->CreateTextFormat(
          font, nullptr, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_NORMAL,
          DWRITE_FONT_STRETCH_NORMAL, size, L"zh-cn", &format)))
    return false;
  format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
  if (FAILED(write_->CreateTextLayout(
          text.c_str(), static_cast<UINT32>(text.size()), format.Get(),
          1000000.0f, 4096.0f, &line.layout)))
    return false;


  ComPtr<IDWriteTypography> typography;
  if (SUCCEEDED(write_->CreateTypography(&typography))) {
    typography->AddFontFeature({DWRITE_FONT_FEATURE_TAG_STANDARD_LIGATURES, 0});
    typography->AddFontFeature(
        {DWRITE_FONT_FEATURE_TAG_CONTEXTUAL_LIGATURES, 0});
    typography->AddFontFeature(
        {DWRITE_FONT_FEATURE_TAG_CONTEXTUAL_ALTERNATES, 0});
    line.layout->SetTypography(
        typography.Get(), {0, static_cast<UINT32>(text.size())});
  }

  DWRITE_TEXT_METRICS metrics = {};
  if (FAILED(line.layout->GetMetrics(&metrics))) return false;
  const float width = std::max(1.0f, metrics.width);
  line.fit = std::min(1.0f, 8160.0f / width);
  line.width = std::ceil(width * line.fit);
  line.height = std::ceil(metrics.height * line.fit);
  DWRITE_LINE_METRICS first = {};
  UINT32 count = 0;
  line.layout->GetLineMetrics(&first, 1, &count);
  line.baseline = std::round(first.baseline * line.fit);
  return true;
}

bool DesktopLyricsRenderer::RasterizeLine(Line& line,
                                          const DesktopLyricsData& data,
                                          bool primary) {
  if (!line.layout) return true;
  ComPtr<ID2D1Factory> factory;
  target_->GetFactory(&factory);
  const float stroke_width =
      data.stroke
          ? std::clamp(2.0f * scale_ * (primary ? 1.0f : kSubScale), 1.3f, 4.5f)
          : 0.0f;

  GlyphCollector collector;
  line.layout->Draw(nullptr, &collector, 0.0f, 0.0f);

  auto draw_layer = [&](bool colored, ComPtr<ID2D1Bitmap>& result) -> bool {
    ComPtr<ID2D1BitmapRenderTarget> canvas;
    const auto extent =
        D2D1::SizeF(line.width + 2 * kGutter, line.height + 2 * kGutter);
    if (FAILED(target_->CreateCompatibleRenderTarget(extent, &canvas)))
      return false;
    canvas->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    ComPtr<ID2D1SolidColorBrush> outline_ink;
    ComPtr<ID2D1SolidColorBrush> white_ink;
    if (FAILED(canvas->CreateSolidColorBrush(D2D1::ColorF(0x000000, 0.80f),
                                             &outline_ink)) ||
        FAILED(canvas->CreateSolidColorBrush(D2D1::ColorF(0xffffff, 1.0f),
                                             &white_ink)))
      return false;

    ComPtr<ID2D1LinearGradientBrush> gradient;
    if (colored) {
      D2D1_GRADIENT_STOP stops_data[] = {{0.0f, D2D1::ColorF(data.top, 1.0f)},
                                         {1.0f, D2D1::ColorF(data.bottom, 1.0f)}};
      ComPtr<ID2D1GradientStopCollection> stops;
      if (FAILED(canvas->CreateGradientStopCollection(stops_data, 2, &stops)) ||
          FAILED(canvas->CreateLinearGradientBrush(
              D2D1::LinearGradientBrushProperties(
                  D2D1::Point2F(0, kGutter + line.height * 0.18f),
                  D2D1::Point2F(0, kGutter + line.height * 0.88f)),
              stops.Get(), &gradient)))
        return false;
    }
    ID2D1Brush* fill =
        colored ? static_cast<ID2D1Brush*>(gradient.Get())
                : static_cast<ID2D1Brush*>(white_ink.Get());

    canvas->BeginDraw();
    canvas->Clear(D2D1::ColorF(0, 0.0f));
    if (!collector.has_inline_object && !collector.glyphs.empty()) {
      for (const auto& g : collector.glyphs) {
        if (g.whitespace) continue;
        DrawSingleGlyphWithOutline(
            canvas.Get(), factory.Get(), glyph_stroke_.Get(), outline_ink.Get(),
            fill, g, line.fit, kGutter + g.origin_x * line.fit,
            kGutter + g.origin_y * line.fit, stroke_width);
      }
    } else {
      canvas->SetTransform(D2D1::Matrix3x2F::Scale(line.fit, line.fit) *
                           D2D1::Matrix3x2F::Translation(kGutter, kGutter));
      if (stroke_width > 0.0f) {
        const float r = stroke_width * 0.5f / std::max(0.01f, line.fit);
        for (int y = -1; y <= 1; ++y) {
          for (int x = -1; x <= 1; ++x) {
            if (x == 0 && y == 0) continue;
            outline_ink->SetColor(
                D2D1::ColorF(0x000000, (x && y) ? 0.24f : 0.42f));
            canvas->DrawTextLayout(D2D1::Point2F(r * x, r * y),
                                   line.layout.Get(), outline_ink.Get());
          }
        }
      }
      canvas->DrawTextLayout(D2D1::Point2F(), line.layout.Get(), fill);
      canvas->SetTransform(D2D1::Matrix3x2F::Identity());
    }
    return SUCCEEDED(canvas->EndDraw()) &&
           SUCCEEDED(canvas->GetBitmap(&result));
  };

  if (primary) {
    return draw_layer(true, line.sung);
  }
  return draw_layer(!data.preview, line.normal);
}

bool DesktopLyricsRenderer::BuildGlyphAtlas(Line& line,
                                            const DesktopLyricsData& data) {
  line.glyphs.clear();
  line.sung_atlas.Reset();
  line.normal_atlas.Reset();
  if (!line.layout || line.words.empty()) return true;

  GlyphCollector collector;
  if (FAILED(line.layout->Draw(nullptr, &collector, 0.0f, 0.0f)) ||
      collector.has_inline_object || collector.glyphs.empty()) {
    return true;
  }

  struct Slot {
    size_t collected_index = 0;
    float slot_x = 0;
    float slot_y = 0;
    float slot_w = 0;
    float slot_h = 0;
    float ink_left = 0;
  };

  const float row_h = std::ceil(line.height) + 2.0f * kGutter;
  float pen_x = 0.0f;
  float pen_y = 0.0f;
  float atlas_w = 0.0f;
  std::vector<Slot> slots;
  slots.reserve(collector.glyphs.size());

  for (size_t i = 0; i < collector.glyphs.size(); ++i) {
    const auto& g = collector.glyphs[i];
    if (g.whitespace) continue;
    const float ink_left = std::floor(g.ink_left * line.fit);
    const float ink_right =
        std::max(ink_left + 1.0f, std::ceil(g.ink_right * line.fit));
    const float slot_w = (ink_right - ink_left) + 2.0f * kGutter;
    if (pen_x > 0.0f && pen_x + slot_w > kMaxAtlasWidth) {
      pen_x = 0.0f;
      pen_y += row_h;
    }
    slots.push_back({i, pen_x, pen_y, slot_w, row_h, ink_left});

    Line::Glyph out;
    out.advance_left = g.adv_left * line.fit;
    out.advance_right = g.adv_right * line.fit;
    out.center = (out.advance_left + out.advance_right) * 0.5f;
    out.draw_x = ink_left - kGutter;
    out.draw_y = -line.baseline - kGutter;
    out.atlas_rect = D2D1::RectF(pen_x, pen_y, pen_x + slot_w, pen_y + row_h);
    line.glyphs.push_back(out);

    pen_x += slot_w;
    atlas_w = std::max(atlas_w, pen_x);
  }

  if (slots.empty()) return true;
  const float atlas_h = pen_y + row_h;

  ComPtr<ID2D1Factory> factory;
  target_->GetFactory(&factory);
  const float stroke_width =
      data.stroke ? std::clamp(2.0f * scale_, 1.4f, 4.5f) : 0.0f;

  auto render_atlas = [&](bool colored, ComPtr<ID2D1Bitmap>& out_bmp) -> bool {
    ComPtr<ID2D1BitmapRenderTarget> canvas;
    if (FAILED(target_->CreateCompatibleRenderTarget(
            D2D1::SizeF(atlas_w, atlas_h), &canvas)))
      return false;
    canvas->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    ComPtr<ID2D1SolidColorBrush> outline_ink;
    ComPtr<ID2D1SolidColorBrush> white_ink;
    if (FAILED(canvas->CreateSolidColorBrush(D2D1::ColorF(0x000000, 0.80f),
                                             &outline_ink)) ||
        FAILED(canvas->CreateSolidColorBrush(D2D1::ColorF(0xffffff, 1.0f),
                                             &white_ink)))
      return false;

    ComPtr<ID2D1LinearGradientBrush> gradient;
    const bool use_gradient =
        colored && (data.top != 0xffffff || data.bottom != 0xffffff);
    if (use_gradient) {
      D2D1_GRADIENT_STOP stops_data[] = {
          {0.0f, D2D1::ColorF(data.top, 1.0f)},
          {1.0f, D2D1::ColorF(data.bottom, 1.0f)}};
      ComPtr<ID2D1GradientStopCollection> stops;
      if (FAILED(canvas->CreateGradientStopCollection(stops_data, 2, &stops)) ||
          FAILED(canvas->CreateLinearGradientBrush(
              D2D1::LinearGradientBrushProperties(
                  D2D1::Point2F(0, kGutter + line.height * 0.18f),
                  D2D1::Point2F(0, kGutter + line.height * 0.88f)),
              stops.Get(), &gradient)))
        return false;
    }

    canvas->BeginDraw();
    canvas->Clear(D2D1::ColorF(0, 0.0f));
    for (const auto& s : slots) {
      const auto& g = collector.glyphs[s.collected_index];
      if (use_gradient) {
        gradient->SetTransform(D2D1::Matrix3x2F::Translation(0.0f, s.slot_y));
      }
      ID2D1Brush* fill =
          use_gradient ? static_cast<ID2D1Brush*>(gradient.Get())
                       : static_cast<ID2D1Brush*>(white_ink.Get());
      const float origin_x =
          s.slot_x + kGutter + (g.origin_x * line.fit - s.ink_left);
      const float origin_y = s.slot_y + kGutter + g.origin_y * line.fit;
      DrawSingleGlyphWithOutline(canvas.Get(), factory.Get(),
                                 glyph_stroke_.Get(), outline_ink.Get(), fill,
                                 g, line.fit, origin_x, origin_y, stroke_width);
    }
    return SUCCEEDED(canvas->EndDraw()) &&
           SUCCEEDED(canvas->GetBitmap(&out_bmp));
  };

  line.monochrome_sweep = (data.top == 0xffffff && data.bottom == 0xffffff);
  if (!render_atlas(true, line.sung_atlas)) return false;
  if (!line.monochrome_sweep && !render_atlas(false, line.normal_atlas))
    return false;
  return true;
}

bool DesktopLyricsRenderer::Layout(const DesktopLyricsData& data, float scale,
                                   int width, bool animate) {
  if (!Init()) return false;
  scale_ = scale;
  alignment_ = data.alignment;
  padding_ = std::round(kInset * scale);

  // Window height and row baselines depend ONLY on user font size, line-count
  // mode and monitor DPI — NEVER on has_lyrics or text metrics. Switching songs
  // or waiting for async lyric downloads will never resize or shake the window.
  const float font_size = data.size * kLyricScale * scale;
  const float subtitle_size = font_size * kSubScale;
  const wchar_t* family = data.font.empty() ? L"Segoe UI" : data.font.c_str();

  if (animate) {
    last_interrupted_ = main_.painted_opacity > 0.01f;
    last_clock_ms_ = clock_ms_;
    last_progress_ = progress_;
    last_engage_ = engage_;
    last_main_ = std::move(main_);
    last_sub_ = std::move(sub_);
  }

  if (!Measure(main_, data.text, family, font_size) ||
      !Measure(sub_, data.subtitle, family, subtitle_size))
    return false;

  main_.line_start_ms = data.line_start_ms;
  main_.line_end_ms = data.line_end_ms;
  main_.base_alpha = 1.0f;
  sub_.is_preview = data.preview;
  sub_.base_alpha = data.preview ? kUnsungAlpha : 0.96f;

  lift_ = std::max(2.0f * scale, std::round(0.11f * font_size));
  lift_range_ = 3.0f * font_size;
  feather_ = 0.25f * font_size;

  clip_top_ = std::round(kLyricTop * scale);
  primary_y_ = clip_top_ + lift_ + std::round(1.10f * font_size);
  secondary_y_ = primary_y_ + std::round(1.02f * font_size);
  clip_bottom_ = data.two_lines
                     ? secondary_y_ + std::round(0.32f * font_size)
                     : primary_y_ + std::round(0.34f * font_size);
  const int target_height =
      static_cast<int>(std::ceil(clip_bottom_ + kInset * scale));
  if (!Resize(width, target_height)) return false;

  auto& edges = main_.edges;
  for (int32_t end : data.word_ends) {
    if (!main_.layout || end < 0 ||
        static_cast<size_t>(end) > data.text.size()) {
      edges.clear();
      break;
    }
    float x = 0, y = 0;
    DWRITE_HIT_TEST_METRICS hit = {};
    if (end > 0 && FAILED(main_.layout->HitTestTextPosition(end - 1, TRUE, &x,
                                                            &y, &hit))) {
      edges.clear();
      break;
    }
    edges.push_back(std::clamp(x * main_.fit, 0.0f, main_.width));
  }
  if (!edges.empty()) edges.back() = main_.width;

  if (!edges.empty()) {
    const bool has_word_times = data.word_starts.size() == edges.size() &&
                                data.word_stops.size() == edges.size();
    main_.words.reserve(edges.size());
    for (size_t i = 0; i < edges.size(); ++i) {
      const float left = i == 0 ? 0.0f : edges[i - 1];
      const float right = std::max(left, edges[i]);
      int32_t start_ms = 0;
      int32_t end_ms = 0;
      if (has_word_times) {
        start_ms = data.word_starts[i];
        end_ms = std::max(start_ms, data.word_stops[i]);
      } else {
        const int32_t span =
            std::max(1, data.line_end_ms - data.line_start_ms);
        start_ms = data.line_start_ms +
                   static_cast<int32_t>((span * i) / edges.size());
        end_ms = data.line_start_ms +
                 static_cast<int32_t>((span * (i + 1)) / edges.size());
      }
      main_.words.push_back({left, right, start_ms, end_ms});
    }
  }

  if (!LayoutToolbar(data) || !RasterizeLine(main_, data, true) ||
      !RasterizeLine(sub_, data, false))
    return false;
  return BuildGlyphAtlas(main_, data);
}

bool DesktopLyricsRenderer::needs_progress() const {
  return !main_.words.empty() ||
         std::max(main_.width, sub_.width) > size_.cx - 2 * padding_;
}

bool DesktopLyricsRenderer::has_active_motion(double clock_ms) const {
  if (main_.scroll_settling || sub_.scroll_settling) return true;
  if (!main_.words.empty()) {
    if (clock_ms <= static_cast<double>(main_.words.back().end_ms) + 80.0)
      return true;
  } else if (main_.width > size_.cx - 2 * padding_ &&
             main_.line_end_ms > main_.line_start_ms) {
    if (clock_ms <= static_cast<double>(main_.line_end_ms) + 80.0) return true;
  }
  return false;
}

DesktopLyricsRenderer::SweepState DesktopLyricsRenderer::ComputeSweep(
    const Line& line, double clock_ms, double progress) const {
  SweepState s;
  if (line.words.empty()) return s;

  s.active = true;
  const float half_range = std::max(1.0f, lift_range_ * 0.5f);
  const bool valid_times = line.words.back().end_ms > line.words.front().start_ms;
  if (valid_times && clock_ms >= 0.0) {
    const double first_start = static_cast<double>(line.words.front().start_ms);
    const double last_end = static_cast<double>(line.words.back().end_ms);
    if (clock_ms <= first_start) {
      s.cursor_left = line.words.front().left - feather_;
      const float pre = std::clamp(
          static_cast<float>((first_start - clock_ms) / 220.0), 0.0f, 1.0f);
      s.flat_cursor = line.words.front().left - half_range * pre;
      return s;
    }
    if (clock_ms >= last_end) {
      s.cursor_left = line.width;
      s.flat_cursor = feather_ + line.width;
      s.completed = true;
      return s;
    }
    for (size_t i = 0; i < line.words.size(); ++i) {
      const auto& w = line.words[i];
      if (clock_ms < static_cast<double>(w.start_ms)) {
        s.cursor_left = i == 0 ? w.left - feather_ : line.words[i - 1].right;
        s.flat_cursor = feather_ + s.cursor_left;
        return s;
      }
      if (clock_ms <= static_cast<double>(w.end_ms)) {
        const float span_ms =
            static_cast<float>(std::max(1, w.end_ms - w.start_ms));
        const float u = std::clamp(
            static_cast<float>((clock_ms - w.start_ms) / span_ms), 0.0f, 1.0f);
        if (i == 0) {
          const float span_px = (w.right - w.left) + feather_;
          s.cursor_left = (w.left - feather_) + span_px * u;
        } else {
          s.cursor_left = w.left + (w.right - w.left) * u;
        }
        s.flat_cursor = feather_ + s.cursor_left;
        return s;
      }
    }
  }

  // Fallback to fractional word index progress.
  if (progress <= 0.0) {
    s.cursor_left = -feather_;
    s.flat_cursor = 0.0f;
    return s;
  }
  if (progress >= static_cast<double>(line.words.size())) {
    s.cursor_left = line.width;
    s.flat_cursor = feather_ + line.width;
    s.completed = true;
    return s;
  }
  const size_t i = static_cast<size_t>(progress);
  const float u = static_cast<float>(progress - static_cast<double>(i));
  const auto& w = line.words[i];
  if (i == 0) {
    s.cursor_left = (w.left - feather_) + ((w.right - w.left) + feather_) * u;
  } else {
    s.cursor_left = w.left + (w.right - w.left) * u;
  }
  s.flat_cursor = feather_ + s.cursor_left;
  return s;
}

float DesktopLyricsRenderer::UpdateScroll(const Line& line, float cursor_x,
                                          float dt_ms, bool snap) const {
  const float available = std::max(1.0f, size_.cx - 2.0f * padding_);
  if (line.width <= available) {
    line.smoothed_scroll = 0.0f;
    line.scroll_initialized = true;
    line.scroll_settling = false;
    return 0.0f;
  }
  const float target =
      std::clamp(cursor_x - available * 0.5f, 0.0f, line.width - available);
  if (snap || !line.scroll_initialized || dt_ms <= 0.0f || dt_ms > 1000.0f) {
    line.smoothed_scroll = target;
    line.scroll_initialized = true;
    line.scroll_settling = false;
    return target;
  }
  // Exact SingleLineScrollAnimator exponential smoothing (tau = 250ms).
  const float alpha = 1.0f - std::exp(-dt_ms / 250.0f);
  line.smoothed_scroll += (target - line.smoothed_scroll) * alpha;
  if (std::abs(target - line.smoothed_scroll) < 0.15f) {
    line.smoothed_scroll = target;
    line.scroll_settling = false;
  } else {
    line.scroll_settling = true;
  }
  return line.smoothed_scroll;
}

float DesktopLyricsRenderer::RiseAt(const Line& line, float flat_center,
                                    float flat_cursor, float engage) const {
  const float total_flat = feather_ + line.width;
  const float half_range = std::max(1.0f, lift_range_ * 0.5f);
  const float phase =
      (flat_center - flat_cursor + half_range) / std::max(1.0f, lift_range_);
  float raw = 0.0f;
  if (phase <= 0.0f) {
    raw = 1.0f;
  } else if (phase >= 1.0f) {
    raw = 0.0f;
  } else {
    float settle = 0.0f;
    const float rem = total_flat - flat_cursor;
    if (rem < half_range) {
      const float tail = std::clamp(1.0f - rem / half_range, 0.0f, 1.0f);
      settle = tail * tail;
    }
    raw = std::cos(phase * kPi) * (1.0f - settle) * 0.5f +
          (1.0f + settle) * 0.5f;
  }
  return raw * engage;
}

float DesktopLyricsRenderer::LineOriginX(const Line& line,
                                         float available) const {
  if (line.width >= available) return padding_;
  switch (alignment_) {
    case DesktopLyricsAlignment::kCenter:
      return padding_ + (available - line.width) * 0.5f;
    case DesktopLyricsAlignment::kRight:
      return padding_ + (available - line.width);
    case DesktopLyricsAlignment::kLeft:
      return padding_;
  }
  return padding_;
}

void DesktopLyricsRenderer::DrawLine(const Line& line, float baseline,
                                     float scale_factor, float opacity,
                                     double clock_ms, double progress,
                                     float engage, float dt_ms,
                                     bool snap_scroll) {
  const float effective_opacity = std::clamp(opacity, 0.0f, 1.0f);
  line.painted_baseline = baseline;
  line.painted_scale = scale_factor;
  line.painted_opacity = effective_opacity;
  if (!line.layout || effective_opacity <= 0.002f) return;

  const float available = std::max(1.0f, size_.cx - 2.0f * padding_);
  const float base_x = LineOriginX(line, available);
  float pivot_x = padding_;
  if (line.width < available) {
    if (alignment_ == DesktopLyricsAlignment::kCenter) {
      pivot_x = padding_ + available * 0.5f;
    } else if (alignment_ == DesktopLyricsAlignment::kRight) {
      pivot_x = padding_ + available;
    }
  }
  const bool scaled = std::abs(scale_factor - 1.0f) > 0.002f;
  if (scaled) {
    target_->SetTransform(D2D1::Matrix3x2F::Scale(
        scale_factor, scale_factor, D2D1::Point2F(pivot_x, baseline)));
  }

  // Non-karaoke line (secondary row, plain LRC line, or track title fallback).
  if (line.words.empty() || line.glyphs.empty() || !line.sung_atlas) {
    float cursor_x = 0.0f;
    if (line.width > available) {
      if (line.line_end_ms > line.line_start_ms && clock_ms >= 0.0) {
        const float frac = std::clamp(
            static_cast<float>((clock_ms - line.line_start_ms) /
                               static_cast<double>(line.line_end_ms -
                                                   line.line_start_ms)),
            0.0f, 1.0f);
        cursor_x = line.width * frac;
      } else if (progress > 0.0) {
        cursor_x = line.width * std::clamp(static_cast<float>(progress), 0.0f,
                                           1.0f);
      }
    }
    const float scroll = UpdateScroll(line, cursor_x, dt_ms, snap_scroll);
    ID2D1Bitmap* image = line.sung ? line.sung.Get() : line.normal.Get();
    if (image) {
      const float visible = std::min(line.width, available);
      const float w = visible + 2.0f * kGutter;
      const float h = line.height + 2.0f * kGutter;
      const float x = base_x - kGutter;
      const float y = baseline - line.baseline - kGutter;
      target_->DrawBitmap(
          image, D2D1::RectF(x, y, x + w, y + h),
          effective_opacity * line.base_alpha,
          D2D1_BITMAP_INTERPOLATION_MODE_LINEAR,
          D2D1::RectF(scroll, 0.0f, scroll + w, h));
    }
    if (scaled) target_->SetTransform(D2D1::Matrix3x2F::Identity());
    return;
  }

  const SweepState sweep = ComputeSweep(line, clock_ms, progress);
  const float scroll = UpdateScroll(
      line, std::clamp(sweep.cursor_left + feather_ * 0.5f, 0.0f, line.width),
      dt_ms, snap_scroll);

  const float view_left = padding_ - kGutter;
  const float view_right = padding_ + available + kGutter;
  const float layer_top = baseline - line.baseline - lift_ - 2.0f * kGutter;
  const float layer_bottom =
      baseline - line.baseline + line.height + lift_ + 2.0f * kGutter;
  const auto layer_bounds =
      D2D1::RectF(view_left, layer_top, view_right, layer_bottom);

  auto draw_glyphs = [&](ID2D1Bitmap* atlas, float min_screen_x,
                         float max_screen_x, float pass_alpha) {
    if (!atlas || pass_alpha <= 0.002f) return;
    for (const auto& g : line.glyphs) {
      const float sw = g.atlas_rect.right - g.atlas_rect.left;
      const float sh = g.atlas_rect.bottom - g.atlas_rect.top;
      const float gx = base_x + g.draw_x - scroll;
      if (gx + sw <= std::max(view_left, min_screen_x) ||
          gx >= std::min(view_right, max_screen_x)) {
        continue;
      }
      const float rise =
          sweep.completed
              ? engage
              : RiseAt(line, feather_ + g.center, sweep.flat_cursor, engage);
      const float dy = -lift_ * rise;
      const float gy = baseline + dy + g.draw_y;
      target_->DrawBitmap(atlas, D2D1::RectF(gx, gy, gx + sw, gy + sh),
                          pass_alpha, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR,
                          g.atlas_rect);
    }
  };

  if (sweep.completed) {
    draw_glyphs(line.sung_atlas.Get(), view_left, view_right,
                effective_opacity);
    if (scaled) target_->SetTransform(D2D1::Matrix3x2F::Identity());
    return;
  }

  const float g0 = base_x + sweep.cursor_left - scroll;
  const float g1 = g0 + std::max(1.0f, feather_);

  if (g1 <= view_left) {
    ID2D1Bitmap* unsung =
        line.monochrome_sweep ? line.sung_atlas.Get() : line.normal_atlas.Get();
    draw_glyphs(unsung, view_left, view_right,
                effective_opacity * kUnsungAlpha);
    if (scaled) target_->SetTransform(D2D1::Matrix3x2F::Identity());
    return;
  }
  if (g0 >= view_right) {
    draw_glyphs(line.sung_atlas.Get(), view_left, view_right,
                effective_opacity);
    if (scaled) target_->SetTransform(D2D1::Matrix3x2F::Identity());
    return;
  }

  auto make_horizontal_mask =
      [&](float a0, float a1,
          ComPtr<ID2D1LinearGradientBrush>& brush) -> bool {
    D2D1_GRADIENT_STOP stops_data[] = {
        {0.0f, D2D1::ColorF(1.0f, 1.0f, 1.0f, a0)},
        {1.0f, D2D1::ColorF(1.0f, 1.0f, 1.0f, a1)}};
    ComPtr<ID2D1GradientStopCollection> stops;
    if (FAILED(target_->CreateGradientStopCollection(stops_data, 2, &stops)))
      return false;
    return SUCCEEDED(target_->CreateLinearGradientBrush(
        D2D1::LinearGradientBrushProperties(D2D1::Point2F(g0, 0.0f),
                                            D2D1::Point2F(g1, 0.0f)),
        stops.Get(), &brush));
  };

  target_->PushAxisAlignedClip(layer_bounds, D2D1_ANTIALIAS_MODE_ALIASED);
  if (line.monochrome_sweep) {
    ComPtr<ID2D1LinearGradientBrush> mask;
    if (make_horizontal_mask(effective_opacity,
                             effective_opacity * kUnsungAlpha, mask)) {
      target_->PushLayer(
          D2D1::LayerParameters(layer_bounds, nullptr,
                                D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
                                D2D1::Matrix3x2F::Identity(), 1.0f, mask.Get()),
          nullptr);
      draw_glyphs(line.sung_atlas.Get(), view_left, view_right, 1.0f);
      target_->PopLayer();
    } else {
      draw_glyphs(line.sung_atlas.Get(), view_left, view_right,
                  effective_opacity);
    }
  } else {
    // Colored highlight preset: complementary continuous masks across [g0, g1]
    // so no glyph is ever sliced vertically.
    ComPtr<ID2D1LinearGradientBrush> sung_mask;
    if (make_horizontal_mask(effective_opacity, 0.0f, sung_mask)) {
      target_->PushLayer(
          D2D1::LayerParameters(
              layer_bounds, nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
              D2D1::Matrix3x2F::Identity(), 1.0f, sung_mask.Get()),
          nullptr);
      draw_glyphs(line.sung_atlas.Get(), view_left, g1, 1.0f);
      target_->PopLayer();
    }
    ComPtr<ID2D1LinearGradientBrush> unsung_mask;
    if (make_horizontal_mask(0.0f, effective_opacity * kUnsungAlpha,
                             unsung_mask)) {
      target_->PushLayer(
          D2D1::LayerParameters(
              layer_bounds, nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
              D2D1::Matrix3x2F::Identity(), 1.0f, unsung_mask.Get()),
          nullptr);
      draw_glyphs(line.normal_atlas.Get(), g0, view_right, 1.0f);
      target_->PopLayer();
    }
  }
  target_->PopAxisAlignedClip();
  if (scaled) target_->SetTransform(D2D1::Matrix3x2F::Identity());
}

bool DesktopLyricsRenderer::Paint(const DesktopLyricsData& data,
                                  const DesktopLyricsFrame& frame) {
  target_->BeginDraw();
  target_->Clear(D2D1::ColorF(0, 0.0f));
  DrawToolbar(data, frame);

  const float t = std::clamp(frame.advance, 0.0f, 1.0f);
  clock_ms_ = frame.clock_ms;
  progress_ = data.progress;
  engage_ = SmoothStep(frame.line_elapsed_ms / 140.0f);

  const float viewport_h = std::max(1.0f, clip_bottom_ - clip_top_);
  const float main_rest_y = primary_y_;

  target_->PushAxisAlignedClip(
      D2D1::RectF(0.0f, clip_top_, static_cast<float>(size_.cx), clip_bottom_),
      D2D1_ANTIALIAS_MODE_ALIASED);

  if (t >= 1.0f || frame.transition == DesktopLyricsTransition::kNone) {
    if (last_main_.layout || last_sub_.layout) {
      last_main_ = {};
      last_sub_ = {};
    }
    DrawLine(main_, main_rest_y, 1.0f, 1.0f, clock_ms_, progress_, engage_,
             frame.dt_ms, false);
    if (data.two_lines) {
      DrawLine(sub_, secondary_y_, 1.0f, 1.0f, clock_ms_, progress_, 1.0f,
               frame.dt_ms, false);
    }
    target_->PopAxisAlignedClip();
    return SUCCEEDED(target_->EndDraw());
  }

  const float ease = FastOutSlowIn(t);
  const float last_main_start_y =
      last_interrupted_ && last_main_.painted_baseline > 0.0f
          ? last_main_.painted_baseline
          : primary_y_;
  const float last_main_start_scale =
      last_interrupted_ ? last_main_.painted_scale : 1.0f;
  const float last_main_start_alpha =
      last_interrupted_ ? last_main_.painted_opacity : 1.0f;
  const float last_sub_start_y =
      last_interrupted_ && last_sub_.painted_baseline > 0.0f
          ? last_sub_.painted_baseline
          : secondary_y_;
  const float last_sub_start_alpha =
      last_interrupted_ ? last_sub_.painted_opacity : 1.0f;

  switch (frame.transition) {
    case DesktopLyricsTransition::kAdvanceTranslation: {
      const float old_clearance =
          std::max(last_main_.height, last_sub_.height) + 4.0f * kGutter;
      const float dy_out = -(viewport_h + old_clearance) * ease;
      const float dy_in = viewport_h * (1.0f - ease);
      const float old_fade =
          1.0f - FastOutSlowIn(std::clamp(t * 1.25f, 0.0f, 1.0f));
      DrawLine(last_main_, last_main_start_y + dy_out, last_main_start_scale,
               last_main_start_alpha * old_fade, last_clock_ms_, last_progress_,
               last_engage_, 0.0f, true);
      if (data.two_lines) {
        DrawLine(last_sub_, last_sub_start_y + dy_out, 1.0f,
                 last_sub_start_alpha * old_fade, last_clock_ms_,
                 last_progress_, 1.0f, 0.0f, true);
      }
      DrawLine(main_, main_rest_y + dy_in, 1.0f, 1.0f, clock_ms_, progress_,
               engage_, frame.dt_ms, false);
      if (data.two_lines) {
        DrawLine(sub_, secondary_y_ + dy_in, 1.0f, 1.0f, clock_ms_, progress_,
                 1.0f, frame.dt_ms, false);
      }
      break;
    }

    case DesktopLyricsTransition::kAdvancePromote: {
      const float fade_out =
          1.0f - FastOutSlowIn(std::clamp(t * (600.0f / 150.0f), 0.0f, 1.0f));
      const float slide = viewport_h / 3.0f;
      DrawLine(last_main_, last_main_start_y - slide * ease,
               last_main_start_scale, last_main_start_alpha * fade_out,
               last_clock_ms_, last_progress_, last_engage_, 0.0f, true);

      const float start_scale =
          std::clamp((kSubScale * (last_sub_.layout ? last_sub_.fit : 1.0f)) /
                         std::max(0.01f, main_.fit),
                     0.65f, 1.0f);
      const float morph_scale = start_scale + (1.0f - start_scale) * ease;
      // At t=0 the baseline sits at secondary_y_ (exact match to last_sub_);
      // as ease -> 1 it lands cleanly at main_rest_y while scaling to 1.0.
      const float morph_y =
          secondary_y_ + (main_rest_y - secondary_y_) * ease;
      DrawLine(main_, morph_y, morph_scale, 1.0f, clock_ms_, progress_, engage_,
               frame.dt_ms, false);

      if (data.two_lines) {
        DrawLine(sub_, secondary_y_ + slide * (1.0f - ease), 1.0f, ease,
                 clock_ms_, progress_, 1.0f, frame.dt_ms, false);
      }
      break;
    }

    case DesktopLyricsTransition::kSwitch:
    case DesktopLyricsTransition::kNone: {
      const float fade_out =
          1.0f - FastOutSlowIn(std::clamp(t * (600.0f / 150.0f), 0.0f, 1.0f));
      const float slide = viewport_h / 3.0f;
      const float dy_out = -slide * ease;
      const float dy_in = slide * (1.0f - ease);
      DrawLine(last_main_, last_main_start_y + dy_out, last_main_start_scale,
               last_main_start_alpha * fade_out, last_clock_ms_, last_progress_,
               last_engage_, 0.0f, true);
      if (data.two_lines) {
        DrawLine(last_sub_, last_sub_start_y + dy_out, 1.0f,
                 last_sub_start_alpha * fade_out, last_clock_ms_,
                 last_progress_, 1.0f, 0.0f, true);
      }
      DrawLine(main_, main_rest_y + dy_in, 1.0f, ease, clock_ms_, progress_,
               engage_, frame.dt_ms, false);
      if (data.two_lines) {
        DrawLine(sub_, secondary_y_ + dy_in, 1.0f, ease, clock_ms_, progress_,
                 1.0f, frame.dt_ms, false);
      }
      break;
    }
  }

  target_->PopAxisAlignedClip();
  return SUCCEEDED(target_->EndDraw());
}
