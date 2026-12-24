#include <algorithm>
#include <cmath>

#include "desktop_lyrics_renderer.h"

namespace {
using D2D1::ColorF;
using D2D1::Matrix3x2F;
using D2D1::Point2F;
using D2D1::RectF;
using D2D1::RoundedRect;

// Compact logical toolbar dimensions. They are intentionally independent of
// the large lyric font so controls remain auxiliary at high DPI.
constexpr float kCover = 32.0f;
constexpr float kSpacing = 36.0f;
constexpr float kCenter = 28.0f;
constexpr float kLabel = 52.0f;
// Toolbar icon paths and typography were authored in a 1.6x reference space
// (hover box -25.6..25.6 -> +-16dp = +-kCover/2). Multiplying by 0.625 maps
// that coordinate space back to 1dp so scaling remains linear at every DPI.
constexpr float kToolbarGlyphScale = 0.625f;
}  // namespace

RECT DesktopLyricsRenderer::ButtonRect(int index, bool editing) const {
  const float s = header_scale_;
  float cx = 0.0f;
  if (index == kClose) {
    cx = size_.cx - kCenter * s;
  } else {
    int slot = 0;
    switch (index) {
      case kStyle:
        slot = -2;
        break;
      case kPrevious:
      case kSmaller:
        slot = -1;
        break;
      case kPlay:
      case kLarger:
        slot = 0;
        break;
      case kNext:
      case kColor:
        slot = 1;
        break;
      case kAlign:
        slot = 2;
        break;
      case kStroke:
        slot = 3;
        break;
      case kLock:
        slot = editing ? 4 : 2;
        break;
      default:
        slot = 0;
        break;
    }
    cx = size_.cx / 2.0f + slot * kSpacing * s;
  }
  const float cy = kCenter * scale_;
  const float r = kCover * s / 2;
  return {std::lround(cx - r), std::lround(cy - r), std::lround(cx + r),
          std::lround(cy + r)};
}

int DesktopLyricsRenderer::ButtonAt(POINT point, bool editing) const {
  static constexpr int kPlaybackButtons[] = {kStyle, kPrevious, kPlay,
                                             kNext,  kLock,     kClose};
  static constexpr int kEditButtons[] = {kStyle,  kSmaller, kLarger, kColor,
                                         kAlign,  kStroke,  kLock,   kClose};
  const int* buttons = editing ? kEditButtons : kPlaybackButtons;
  const size_t count =
      editing ? std::size(kEditButtons) : std::size(kPlaybackButtons);
  for (size_t i = 0; i < count; ++i) {
    const int id = buttons[i];
    const auto rect = ButtonRect(id, editing);
    if (PtInRect(&rect, point)) return id;
  }
  return -1;
}

bool DesktopLyricsRenderer::ButtonEnabled(const DesktopLyricsData& data,
                                          int index) {
  switch (index) {
    case kPrevious:
      return data.previous;
    case kPlay:
      return data.can_play;
    case kNext:
      return data.next;
    case kSmaller:
      return data.size > 18;
    case kLarger:
      return data.size < 60;
    default:
      return true;
  }
}

bool DesktopLyricsRenderer::LayoutToolbar(const DesktopLyricsData& data) {
  // Keep transport centered even with an exceptionally long title. When the
  // window is narrower than 450 logical pixels, header_scale_ drops below
  // scale_ so button slots and icons compress horizontally, while the cover
  // and toolbar vertical alignment stay anchored to the monitor DPI.
  header_scale_ = std::min(scale_, size_.cx / 450.0f);
  icon_scale_ = header_scale_ * kToolbarGlyphScale;
  const float available = ButtonRect(kStyle).left - (kLabel + 8) * scale_;
  title_.Reset();
  artist_.Reset();
  if (available >= 42 * scale_) {
    ComPtr<IDWriteTextFormat> format;
    if (FAILED(write_->CreateTextFormat(
            L"Segoe UI", nullptr, DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
            20.0f * kToolbarGlyphScale * scale_, L"zh-cn", &format)))
      return false;
    format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
    DWRITE_TRIMMING trim = {DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
    ComPtr<IDWriteInlineObject> ellipsis;
    if (SUCCEEDED(write_->CreateEllipsisTrimmingSign(format.Get(), &ellipsis)))
      format->SetTrimming(&trim, ellipsis.Get());
    auto layout = [&](const std::wstring& text,
                      ComPtr<IDWriteTextLayout>& output) {
      if (!text.empty())
        write_->CreateTextLayout(text.c_str(), static_cast<UINT32>(text.size()),
                                 format.Get(), available, kCover / 2 * scale_,
                                 &output);
    };
    layout(data.title, title_);
    layout(data.artist, artist_);
  }
  const float edit_font_size = 17.0f * icon_scale_;
  if (!edit_font_ ||
      std::abs(edit_font_->GetFontSize() - edit_font_size) > 0.01f) {
    if (FAILED(write_->CreateTextFormat(
            L"Segoe UI", nullptr, DWRITE_FONT_WEIGHT_SEMI_BOLD,
            DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
            edit_font_size, L"zh-cn", &edit_font_)))
      return false;
    edit_font_->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
    edit_font_->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
  }
  if (triangle_ && lock_body_ && lock_shackle_closed_ && lock_shackle_open_ &&
      lock_stroke_)
    return true;
  ComPtr<ID2D1Factory> factory;
  target_->GetFactory(&factory);
  if (!triangle_) {
    ComPtr<ID2D1GeometrySink> path;
    if (FAILED(factory->CreatePathGeometry(&triangle_)) ||
        FAILED(triangle_->Open(&path)))
      return false;
    path->BeginFigure(Point2F(-10, -10.4f), D2D1_FIGURE_BEGIN_FILLED);
    path->AddQuadraticBezier(D2D1::QuadraticBezierSegment(
        Point2F(-10, -14), Point2F(-6.4f, -12.1f)));
    path->AddLine(Point2F(13.2f, -2.2f));
    path->AddQuadraticBezier(D2D1::QuadraticBezierSegment(
        Point2F(17, 0), Point2F(13.2f, 2.2f)));
    path->AddLine(Point2F(-6.4f, 12.1f));
    path->AddQuadraticBezier(D2D1::QuadraticBezierSegment(
        Point2F(-10, 14), Point2F(-10, 10.4f)));
    path->EndFigure(D2D1_FIGURE_END_CLOSED);
    if (FAILED(path->Close())) return false;
  }

  if (FAILED(factory->CreateRoundedRectangleGeometry(
          RoundedRect(RectF(-8.2f, -1.2f, 8.2f, 9.8f), 2.8f, 2.8f),
          &lock_body_)))
    return false;

  auto createShackle = [&](ComPtr<ID2D1PathGeometry>& output, bool open) {
    if (FAILED(factory->CreatePathGeometry(&output))) return false;
    ComPtr<ID2D1GeometrySink> sink;
    if (FAILED(output->Open(&sink))) return false;
    constexpr float kRadius = 4.6f;
    const float center_y = open ? -5.2f : -5.0f;
    sink->BeginFigure(Point2F(-kRadius, -1.6f), D2D1_FIGURE_BEGIN_HOLLOW);
    sink->AddLine(Point2F(-kRadius, center_y));
    if (open) {
      // Sweep 150 degrees clockwise (180 -> 330 deg) for a clean open gap.
      sink->AddArc(D2D1::ArcSegment(
          Point2F(kRadius * 0.8660254f, center_y - kRadius * 0.5f),
          D2D1::SizeF(kRadius, kRadius), 0.0f, D2D1_SWEEP_DIRECTION_CLOCKWISE,
          D2D1_ARC_SIZE_SMALL));
    } else {
      sink->AddArc(D2D1::ArcSegment(
          Point2F(kRadius, center_y), D2D1::SizeF(kRadius, kRadius), 0.0f,
          D2D1_SWEEP_DIRECTION_CLOCKWISE, D2D1_ARC_SIZE_SMALL));
      sink->AddLine(Point2F(kRadius, -1.6f));
    }
    sink->EndFigure(D2D1_FIGURE_END_OPEN);
    return SUCCEEDED(sink->Close());
  };
  if (!createShackle(lock_shackle_closed_, false) ||
      !createShackle(lock_shackle_open_, true))
    return false;

  D2D1_STROKE_STYLE_PROPERTIES properties = {};
  properties.startCap = D2D1_CAP_STYLE_ROUND;
  properties.endCap = D2D1_CAP_STYLE_ROUND;
  properties.dashCap = D2D1_CAP_STYLE_ROUND;
  properties.lineJoin = D2D1_LINE_JOIN_ROUND;
  properties.miterLimit = 10.0f;
  properties.dashStyle = D2D1_DASH_STYLE_SOLID;
  properties.dashOffset = 0.0f;
  return SUCCEEDED(factory->CreateStrokeStyle(&properties, nullptr, 0,
                                              &lock_stroke_));
}

void DesktopLyricsRenderer::SetCover(int width, int height,
                                     std::vector<uint8_t> rgba) {
  if (cover_ || width == 0) last_cover_ = std::move(cover_);
  if (!target_ || width < 1 || height < 1 || width > 512 || height > 512 ||
      rgba.size() != static_cast<size_t>(width * height * 4))
    return;
  for (size_t i = 0; i < rgba.size(); i += 4) std::swap(rgba[i], rgba[i + 2]);
  ComPtr<ID2D1Bitmap> bitmap;
  const auto properties = D2D1::BitmapProperties(D2D1::PixelFormat(
      DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED));
  if (SUCCEEDED(target_->CreateBitmap(D2D1::SizeU(width, height), rgba.data(),
                                      width * 4, properties, &bitmap))) {
    target_->CreateBitmapBrush(bitmap.Get(), &cover_);
  }
}

void DesktopLyricsRenderer::DrawToolbar(const DesktopLyricsData& data,
                                        const DesktopLyricsFrame& frame) {
  if (frame.cover >= 1.0f) last_cover_.Reset();
  const float s = scale_;
  const float a = frame.controls;
  const float edge = std::max(1.0f, 0.8f * s);
  const auto panel = RoundedRect(
      RectF(edge, edge, size_.cx - edge, size_.cy - edge), 6.5f * s,
      6.5f * s);
  // Non-zero alpha is necessary to receive WM_MOUSEMOVE on empty pixels.
  if (!data.locked || a > 0) {
    const float resting = data.locked ? 0.0f : 1.0f / 255.0f;
    brush_->SetColor(ColorF(0x141414, resting + (0.74f - resting) * a));
    target_->FillRoundedRectangle(panel, brush_.Get());
    if (a > 0) {
      brush_->SetColor(ColorF(0xffffff, 0.095f * a));
      target_->DrawRoundedRectangle(panel, brush_.Get(), 1.35f * s);
    }
  }
  if (a > 0) {
    const float left = padding_;
    const float side = kCover * s;
    if (left + side + 6 * s <= ButtonRect(kStyle).left) {
      auto draw = [&](ID2D1BitmapBrush* image, float factor, float shift,
                      float alpha) {
        if (alpha <= 0) return;
        const float length = side * factor;
        const float x = left + (side - length) / 2;
        const float y = left + (side - length) / 2 + shift * side;
        const auto box =
            RoundedRect(RectF(x, y, x + length, y + length), 6 * s, 6 * s);
        if (image) {
          ComPtr<ID2D1Bitmap> bitmap;
          image->GetBitmap(&bitmap);
          const auto size = bitmap->GetSize();
          const float fit = length / std::min(size.width, size.height);
          image->SetTransform(
              Matrix3x2F::Scale(fit, fit) *
              Matrix3x2F::Translation(x + (length - fit * size.width) / 2,
                                      y + (length - fit * size.height) / 2));
          image->SetOpacity(a * alpha);
          target_->FillRoundedRectangle(box, image);
        } else {
          brush_->SetColor(ColorF(0x405471, a * alpha));
          target_->FillRoundedRectangle(box, brush_.Get());
          brush_->SetColor(ColorF(0xe9edf4, a * alpha));
          target_->DrawText(L"\u266b", 1, edit_font_.Get(), box.rect,
                            brush_.Get());
        }
      };
      const float t = std::clamp(frame.cover, 0.0f, 1.0f);
      const float rest = 1.0f - t;
      const float ease = 1.0f - rest * rest * rest;
      if (t < 1.0f) {
        target_->PushAxisAlignedClip(
            RectF(left, left, left + side, left + side),
            D2D1_ANTIALIAS_MODE_ALIASED);
        if (last_cover_) {
          draw(last_cover_.Get(), 1.0f - 0.25f * ease, -0.25f * ease,
               1.0f - ease);
        }
      }
      // Leave time for cached artwork to arrive before showing a placeholder.
      if (cover_) {
        draw(cover_.Get(), 0.75f + 0.25f * ease, 0.25f * (1.0f - ease), ease);
      } else if (!last_cover_ || t > 0.45f) {
        const float ph = last_cover_
                             ? std::clamp((t - 0.45f) / 0.55f, 0.0f, 1.0f)
                             : ease;
        draw(nullptr, 0.75f + 0.25f * ph, 0.25f * (1.0f - ph), ph);
      }
      if (t < 1.0f) target_->PopAxisAlignedClip();
    }
    if (title_) {
      brush_->SetColor(ColorF(0xebeef1, a));
      target_->DrawTextLayout(
          Point2F(kLabel * s, left + (artist_ ? 0 : side / 4)), title_.Get(),
          brush_.Get());
    }
    if (artist_) {
      brush_->SetColor(ColorF(0xacafb4, a));
      target_->DrawTextLayout(Point2F(kLabel * s, left + side / 2),
                              artist_.Get(), brush_.Get());
    }
    static constexpr int kPlaybackButtons[] = {kStyle, kPrevious, kPlay, kNext,
                                               kClose};
    static constexpr int kEditButtons[] = {kStyle,  kSmaller, kLarger, kColor,
                                           kAlign,  kStroke,  kClose};
    const int* buttons = frame.editing ? kEditButtons : kPlaybackButtons;
    const size_t count =
        frame.editing ? std::size(kEditButtons) : std::size(kPlaybackButtons);
    for (size_t i = 0; i < count; ++i) {
      const int button = buttons[i];
      DrawButton(button, data, frame.editing,
                 frame.hot == button || (button == kStyle && frame.editing), a);
    }
  }
  const float lock = std::min(1.0f, a + frame.unlock);
  if (lock > 0) DrawButton(kLock, data, frame.editing, frame.hot == kLock, lock);
}

void DesktopLyricsRenderer::DrawButton(int index, const DesktopLyricsData& data,
                                       bool editing, bool hot, float opacity) {
  const auto box = ButtonRect(index, editing);
  const float x = (box.left + box.right) / 2.0f;
  const float y = (box.top + box.bottom) / 2.0f;
  const auto transform = Matrix3x2F::Scale(icon_scale_, icon_scale_) *
                         Matrix3x2F::Translation(x, y);
  const bool enabled = ButtonEnabled(data, index);
  target_->SetTransform(transform);
  if (index == kLock && data.locked) {
    const auto badge =
        RoundedRect(RectF(-25.6f, -25.6f, 25.6f, 25.6f), 9.6f, 9.6f);
    // Soft drop shadow + translucent dark-grey rounded square so the white
    // unlock icon remains clearly visible on white and dark backgrounds alike.
    brush_->SetColor(ColorF(0x000000, opacity * 0.14f));
    target_->FillRoundedRectangle(
        RoundedRect(RectF(-25.6f, -24.0f, 25.6f, 27.2f), 9.6f, 9.6f),
        brush_.Get());
    brush_->SetColor(ColorF(0x181818, opacity * 0.36f));
    target_->FillRoundedRectangle(badge, brush_.Get());
    brush_->SetColor(ColorF(0xffffff, opacity * 0.14f));
    target_->DrawRoundedRectangle(badge, brush_.Get(), 1.2f);
  } else if (hot && enabled) {
    brush_->SetColor(ColorF(index == kClose ? 0xc0353e : 0x000000,
                            opacity * (index == kClose ? 0.7f : 0.32f)));
    target_->FillRoundedRectangle(
        RoundedRect(RectF(-25.6f, -25.6f, 25.6f, 25.6f), 6, 6), brush_.Get());
  }
  const float alpha = opacity * (enabled ? 1.0f : 0.38f);
  brush_->SetColor(ColorF(data.locked ? 0xffffff : 0xebeef1, alpha));
  auto bar = [&](float cx, float half_width, float half_height) {
    target_->FillRoundedRectangle(
        RoundedRect(
            RectF(cx - half_width, -half_height, cx + half_width, half_height),
            std::min(half_width, 2.0f), std::min(half_width, 2.0f)),
        brush_.Get());
  };
  auto line = [&](float x1, float y1, float x2, float y2, float weight) {
    target_->DrawLine(Point2F(x1, y1), Point2F(x2, y2), brush_.Get(), weight);
  };
  switch (index) {
    case kStyle:
      line(-8, 7, 0, -12, 2);
      line(0, -12, 8, 7, 2);
      line(-5, 2, 5, 2, 2);
      line(-9, 11, 9, 11, 2);
      break;
    case kPrevious:
    case kNext:
      if (index == kPrevious)
        target_->SetTransform(Matrix3x2F::Scale(-1, 1) * transform);
      bar(9.4f, 1.8f, 11.2f);
      target_->SetTransform(
          Matrix3x2F::Scale(index == kPrevious ? -0.60f : 0.60f, 0.74f) *
          Matrix3x2F::Translation(index == kPrevious ? 5.2f : -5.2f, 0) *
          transform);
      target_->FillGeometry(triangle_.Get(), brush_.Get());
      break;
    case kPlay:
      if (data.playing) {
        bar(-6.0f, 4.3f, 12.5f);
        bar(6.0f, 4.3f, 12.5f);
      } else {
        target_->FillGeometry(triangle_.Get(), brush_.Get());
      }
      break;
    case kLock: {
      // Match the 2px outline weight of the style and close icons with a
      // symmetric circular arc shackle and centered keyhole.
      const uint32_t icon_color = data.locked ? 0xffffff : 0xebeef1;
      brush_->SetColor(ColorF(icon_color, alpha));
      target_->DrawGeometry(data.locked ? lock_shackle_closed_.Get()
                                        : lock_shackle_open_.Get(),
                            brush_.Get(), 2.0f, lock_stroke_.Get());
      target_->DrawGeometry(lock_body_.Get(), brush_.Get(), 2.0f,
                            lock_stroke_.Get());
      target_->FillEllipse(D2D1::Ellipse(Point2F(0.0f, 3.6f), 1.45f, 1.45f),
                           brush_.Get());
      target_->DrawLine(Point2F(0.0f, 4.4f), Point2F(0.0f, 6.2f), brush_.Get(),
                        1.5f, lock_stroke_.Get());
      break;
    }
    case kClose:
      line(-9, -9, 9, 9, 2);
      line(-9, 9, 9, -9, 2);
      break;
    case kSmaller:
    case kLarger:
      target_->SetTransform(Matrix3x2F::Identity());
      target_->DrawText(
          index == kSmaller ? L"A\u2212" : L"A+", 2, edit_font_.Get(),
          RectF(static_cast<float>(box.left), static_cast<float>(box.top),
                static_cast<float>(box.right), static_cast<float>(box.bottom)),
          brush_.Get());
      break;
    case kColor:
      brush_->SetColor(ColorF(data.bottom, alpha));
      target_->FillEllipse(D2D1::Ellipse(Point2F(), 10, 10), brush_.Get());
      brush_->SetColor(ColorF(0xffffff, alpha * 0.35f));
      target_->DrawEllipse(D2D1::Ellipse(Point2F(), 10, 10), brush_.Get(),
                           1.5f);
      break;
    case kAlign: {
      // Three horizontal bars indicating left / center / right alignment.
      float mid_l = -9.5f, mid_r = 2.5f;
      float bot_l = -9.5f, bot_r = 6.0f;
      if (data.alignment == DesktopLyricsAlignment::kCenter) {
        mid_l = -6.0f;
        mid_r = 6.0f;
        bot_l = -7.75f;
        bot_r = 7.75f;
      } else if (data.alignment == DesktopLyricsAlignment::kRight) {
        mid_l = -2.5f;
        mid_r = 9.5f;
        bot_l = -6.0f;
        bot_r = 9.5f;
      }
      target_->DrawLine(Point2F(-9.5f, -7.0f), Point2F(9.5f, -7.0f),
                        brush_.Get(), 2.0f, lock_stroke_.Get());
      target_->DrawLine(Point2F(mid_l, 0.0f), Point2F(mid_r, 0.0f),
                        brush_.Get(), 2.0f, lock_stroke_.Get());
      target_->DrawLine(Point2F(bot_l, 7.0f), Point2F(bot_r, 7.0f),
                        brush_.Get(), 2.0f, lock_stroke_.Get());
      break;
    }
    case kStroke:
      if (data.stroke) {
        brush_->SetColor(ColorF(0xffffff, opacity * 0.18f));
        target_->FillRoundedRectangle(
            RoundedRect(RectF(-22.0f, -22.0f, 22.0f, 22.0f), 6.0f, 6.0f),
            brush_.Get());
      }
      brush_->SetColor(
          ColorF(0xebeef1, alpha * (data.stroke ? 1.0f : 0.48f)));
      target_->SetTransform(Matrix3x2F::Identity());
      target_->DrawText(
          L"\u63cf", 1, edit_font_.Get(),
          RectF(static_cast<float>(box.left), static_cast<float>(box.top),
                static_cast<float>(box.right), static_cast<float>(box.bottom)),
          brush_.Get());
      break;
  }
  target_->SetTransform(Matrix3x2F::Identity());
}
