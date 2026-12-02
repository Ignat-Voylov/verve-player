#include "flutter_window.h"

#include <flutter/method_result.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>

#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

// Окно Flutter-сцены занимает всю клиентскую область, поэтому системный
// WM_NCHITTEST приходит именно ему. На краях возвращаем HTTRANSPARENT:
// Windows передаёт точку родителю, и там начинается изменение размера.
WNDPROC g_view_wndproc = nullptr;

// Общая проверка краёв окна. Возвращает HTLEFT/HTTOP/... либо HTCLIENT.
LRESULT HitTestResizeBorder(HWND hwnd, LPARAM lparam) {
  if (IsZoomed(hwnd)) return HTCLIENT;
  const POINT pt = {static_cast<short>(LOWORD(lparam)),
                    static_cast<short>(HIWORD(lparam))};
  RECT rect;
  if (!GetWindowRect(hwnd, &rect)) return HTCLIENT;
  const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
  const int border = MulDiv(6, dpi, 96);
  const bool left = pt.x >= rect.left && pt.x < rect.left + border;
  const bool right = pt.x < rect.right && pt.x >= rect.right - border;
  const bool top = pt.y >= rect.top && pt.y < rect.top + border;
  const bool bottom = pt.y < rect.bottom && pt.y >= rect.bottom - border;
  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTCLIENT;
}

LRESULT CALLBACK ViewWindowProc(HWND hwnd,
                                UINT message,
                                WPARAM wparam,
                                LPARAM lparam) {
  if (message == WM_NCHITTEST) {
    HWND parent = GetParent(hwnd);
    if (parent != nullptr && HitTestResizeBorder(parent, lparam) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  if (g_view_wndproc != nullptr) {
    return CallWindowProc(g_view_wndproc, hwnd, message, wparam, lparam);
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Края окна. Само окно теперь без системной рамки, и сцена Flutter
  // закрывает всю клиентскую область — поэтому подменяем обработчик окна
  // сцены: на нескольких пикселях у края он уступает место родителю.
  HWND view = flutter_controller_->view()->GetNativeWindow();
  if (view != nullptr) {
    WNDPROC previous = reinterpret_cast<WNDPROC>(SetWindowLongPtr(
        view, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ViewWindowProc)));
    if (previous != nullptr && previous != ViewWindowProc) {
      g_view_wndproc = previous;
    }
  }

  // Канал для путей, брошенных в окно из проводника.
  drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "verve/files",
          &flutter::StandardMethodCodec::GetInstance());
  DragAcceptFiles(GetHandle(), TRUE);

  // Кнопки своей полосы заголовка. Перетаскивание запускает системный цикл
  // перемещения окна, поэтому окно ведёт себя как обычное.
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "verve/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        HWND hwnd = GetHandle();
        if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success();
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "drag") {
          // Захват мыши уже у Flutter — отпускаем его и отдаём нажатие
          // заголовку, чтобы Windows само двигало окно. Координаты курсора
          // важны: иначе окно прыгнет под левый верхний угол экрана.
          ReleaseCapture();
          POINT cursor;
          GetCursorPos(&cursor);
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION,
                      MAKELPARAM(cursor.x, cursor.y));
          result->Success();
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != FALSE));
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // СВОЯ РАМКА ОКНА
  // Клиентская область занимает всё окно: системный заголовок и рамка не
  // рисуются. В развёрнутом виде подгоняем клиент под рабочую область
  // монитора, чтобы не накрыть панель задач.
  if (message == WM_NCCALCSIZE) {
    if (wparam == FALSE) {
      // Предложенный клиент уже совпадает с окном — просто подтверждаем
      // его, чтобы система не вернула заголовок и рамку.
      return 0;
    }
    if (wparam == TRUE) {
      if (IsZoomed(hwnd)) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        MONITORINFO info{};
        info.cbSize = sizeof(MONITORINFO);
        if (GetMonitorInfo(monitor, &info)) {
          params->rgrc[0] = info.rcWork;
        }
      }
      return 0;
    }
  }

  // Развёрнутое окно должно занимать рабочую область, а не весь монитор.
  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    // Минимальный размер задаём в логических пикселях: при 125–150 %
    // масштабе Windows окно не должно становиться меньше вёрстки.
    const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
    info->ptMinTrackSize.x = MulDiv(835, dpi, 96);
    info->ptMinTrackSize.y = MulDiv(610, dpi, 96);
    HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor_info{};
    monitor_info.cbSize = sizeof(MONITORINFO);
    if (GetMonitorInfo(monitor, &monitor_info)) {
      info->ptMaxPosition.x =
          monitor_info.rcWork.left - monitor_info.rcMonitor.left;
      info->ptMaxPosition.y =
          monitor_info.rcWork.top - monitor_info.rcMonitor.top;
      info->ptMaxSize.x =
          monitor_info.rcWork.right - monitor_info.rcWork.left;
      info->ptMaxSize.y =
          monitor_info.rcWork.bottom - monitor_info.rcWork.top;
    }
    return 0;
  }

  // Края окна: курсор над ними принадлежит родителю (сцена уступает его
  // через HTTRANSPARENT), и здесь начинается изменение размера.
  if (message == WM_NCHITTEST) {
    return HitTestResizeBorder(hwnd, lparam);
  }

  // Кнопка «развернуть» должна знать реальное состояние окна: его меняют
  // и наши кнопки, и Win+стрелки, и двойной клик по заголовку.
  if (message == WM_SIZE && window_channel_) {
    window_channel_->InvokeMethod(
        "maximized",
        std::make_unique<flutter::EncodableValue>(IsZoomed(hwnd) != FALSE));
  }

  // Файлы, отпущенные над окном. Система сама создаёт список путей;
  // DragFinish освобождает его после чтения.
  if (message == WM_DROPFILES) {
    auto drop = reinterpret_cast<HDROP>(wparam);
    if (drop != nullptr) {
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      flutter::EncodableList paths;
      for (UINT i = 0; i < count; ++i) {
        const UINT length = DragQueryFileW(drop, i, nullptr, 0);
        std::vector<wchar_t> buffer(length + 1);
        if (DragQueryFileW(drop, i, buffer.data(), length + 1) > 0) {
          paths.emplace_back(Utf8FromUtf16(buffer.data()));
        }
      }
      DragFinish(drop);
      if (drop_channel_ && !paths.empty()) {
        drop_channel_->InvokeMethod(
            "dropped", std::make_unique<flutter::EncodableValue>(paths));
      }
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
