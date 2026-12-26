//
//  LCUI18n.swift
//  LiveContainerSwiftUI
//
//  System-language localization helper for the iOS 18 Home Screen, Game Hub,
//  Widgets, App Library, and Side Navigation Drawer.
//

import Foundation

enum LCUI18n {
    static var isVietnamese: Bool {
        let lang = Locale.preferredLanguages.first?.lowercased() ?? ""
        return lang.hasPrefix("vi")
    }

    static func t(_ key: String) -> String {
        if isVietnamese, let vi = viTable[key] {
            return vi
        }
        return enTable[key] ?? key
    }

    private static let enTable: [String: String] = [
        // Home Screen & Editing
        "search": "Search",
        "search_apps": "Search IPA apps…",
        "no_apps_found": "No apps found",
        "done": "Done",
        "edit": "Edit",
        "edit_home_screen": "Edit Home Screen",
        "add_widget": "Add Widget",
        "add_ipa": "Add IPA",
        "customize_home": "Customize Home Screen",
        "choose_container_msg": "Choose a data container to launch.",
        "default_tag": "Default",
        "installing_ipa": "Installing IPA…",
        "installed": "Installed",

        // App Library
        "app_library": "App Library",
        "app_library_search": "App Library",
        "cat_recently_added": "Recently Added",
        "cat_games_jit": "Games & JIT",
        "cat_shared": "Shared Apps",
        "cat_all_apps": "All Apps",
        "cat_utilities": "Utilities",
        "hidden_folder": "Hidden",
        "hidden_unlock_msg": "Authenticate to view hidden apps",
        "unlock": "Unlock",
        "no_hidden_apps": "No Hidden Apps",

        // Interface Settings
        "interface_home_screen": "Interface & Home Screen",
        "ui_style": "UI Style",
        "ui_style_footer": "Choose between iOS 18 Home Screen or the classic LiveContainer tab interface.",
        "ui_ios18": "iOS 18",
        "ui_ios18_sub": "Home Screen",
        "ui_classic": "Classic",
        "ui_classic_sub": "Tab Bar",
        "app_icon": "App Icon",
        "icon_default": "Red & Blue",
        "icon_gold": "Gold",
        "icon_glass": "Glass",
        "appearance": "Appearance",
        "theme": "Theme",
        "theme_light": "Light",
        "theme_dark": "Dark",
        "theme_auto": "Auto",
        "ios18_icons": "iOS 18 Icons",
        "icons_tinted": "Tinted",
        "accent_color": "Accent Color",
        "home_screen": "Home Screen",
        "game_hub": "Game Hub",
        "large_icons": "Large Icons",
        "dim_wallpaper": "Dim Wallpaper",
        "show_search_pill": "Show Search Pill",
        "open_as_popup": "Open Apps as Pop-up",
        "ask_container": "Ask Container on Launch",
        "wallpaper_section": "Wallpaper (Video / GIF / Photo)",
        "current_wallpaper": "Current Wallpaper",
        "wp_video": "Video",
        "wp_gif": "GIF",
        "wp_photo": "Photo",
        "wp_default": "Default",
        "choose_from_photos": "Choose from Photos (Video / GIF / Photo)",
        "choose_from_files": "Choose from Files (MP4 / MOV / GIF)",
        "reset_wallpaper": "Reset to Default Wallpaper",
        "all_settings": "All Settings",

        // Widgets
        "widgets_gallery": "Widget Gallery",
        "widget_media": "Photo / GIF / Video",
        "widget_media_desc": "Display a photo, animated GIF, or looping short video.",
        "widget_weather": "Weather",
        "widget_weather_desc": "Live local weather, temperature, and conditions.",
        "widget_status": "App Status",
        "widget_status_desc": "Installed apps, active pop-ups, containers & JIT-less status.",
        "widget_clock": "Clock & Date",
        "widget_clock_desc": "Clean iOS 18 digital clock and calendar.",
        "widget_battery": "Battery & Storage",
        "widget_battery_desc": "Live device battery ring and free disk space.",
        "widget_size_small": "Small",
        "widget_size_medium": "Medium",
        "widget_scale": "Widget Display Ratio",
        "widget_active_list": "Active Widgets",
        "widget_pick_media": "Choose Media",
        "widget_no_media": "Tap to pick Photo / GIF / Video",
        "status_apps": "Apps",
        "status_popups": "Pop-ups",
        "status_containers": "Containers",
        "status_cert_ok": "Cert Ready",
        "status_cert_missing": "No Cert",
        "weather_loading": "Updating…",
        "weather_clear": "Clear",
        "weather_cloudy": "Cloudy",
        "weather_rain": "Rain",
        "weather_storm": "Storm",
        "weather_fog": "Fog",
        "battery_title": "Battery",
        "storage_free": "Free",

        // In-App Notifications
        "notifications_section": "In-App Notifications",
        "test_notification": "Send Test Notification",
        "test_stacked_notifications": "Send Stacked Notifications (×3)",
        "now_label": "now",
        "notif_demo_single_body": "In-app iOS notification banner is working smoothly!",
        "notif_demo_1": "IPA installed and ready to launch.",
        "notif_demo_2": "Swipe right to open App Library & Hidden folder.",
        "notif_demo_3": "Double-tap any running app in the side bar to close its pop-up.",

        // Multitask Side Drawer
        "show_popup": "Show Pop-up",
        "minimize_popup": "Minimize Pop-up",
        "restore_popup": "Exit Fullscreen",
        "open_fullscreen": "Open Fullscreen",
        "close_popup": "Close Pop-up",
        "open_as_popup_action": "Open as Pop-up"
    ]

    private static let viTable: [String: String] = [
        // Home Screen & Editing
        "search": "Tìm kiếm",
        "search_apps": "Tìm ứng dụng IPA…",
        "no_apps_found": "Không tìm thấy ứng dụng",
        "done": "Xong",
        "edit": "Sửa",
        "edit_home_screen": "Sửa màn hình chính",
        "add_widget": "Thêm tiện ích",
        "add_ipa": "Thêm IPA",
        "customize_home": "Tùy chỉnh màn hình chính",
        "choose_container_msg": "Chọn container dữ liệu để khởi chạy.",
        "default_tag": "Mặc định",
        "installing_ipa": "Đang cài IPA…",
        "installed": "Đã cài",

        // App Library
        "app_library": "Thư viện ứng dụng",
        "app_library_search": "Thư viện ứng dụng",
        "cat_recently_added": "Mới thêm gần đây",
        "cat_games_jit": "Trò chơi & JIT",
        "cat_shared": "Ứng dụng dùng chung",
        "cat_all_apps": "Tất cả ứng dụng",
        "cat_utilities": "Tiện ích",
        "hidden_folder": "Bị ẩn",
        "hidden_unlock_msg": "Xác thực để xem ứng dụng bị ẩn",
        "unlock": "Mở khóa",
        "no_hidden_apps": "Không có ứng dụng bị ẩn",

        // Interface Settings
        "interface_home_screen": "Giao diện & Màn hình chính",
        "ui_style": "Kiểu giao diện",
        "ui_style_footer": "Chọn giữa Màn hình chính iOS 18 hoặc giao diện Tab cổ điển.",
        "ui_ios18": "iOS 18",
        "ui_ios18_sub": "Màn hình chính",
        "ui_classic": "Cổ điển",
        "ui_classic_sub": "Thanh Tab",
        "app_icon": "Biểu tượng ứng dụng",
        "icon_default": "Xanh Đỏ",
        "icon_gold": "Vàng Gold",
        "icon_glass": "Thủy tinh",
        "appearance": "Giao diện",
        "theme": "Chủ đề",
        "theme_light": "Sáng",
        "theme_dark": "Tối",
        "theme_auto": "Tự động",
        "ios18_icons": "Biểu tượng iOS 18",
        "icons_tinted": "Tô màu",
        "accent_color": "Màu nhấn",
        "home_screen": "Màn hình chính",
        "large_icons": "Biểu tượng lớn",
        "dim_wallpaper": "Làm tối hình nền",
        "show_search_pill": "Hiện thanh tìm kiếm",
        "open_as_popup": "Mở ứng dụng dạng Pop-up",
        "ask_container": "Chọn Container khi mở",
        "wallpaper_section": "Hình nền (Video / GIF / Ảnh)",
        "current_wallpaper": "Hình nền hiện tại",
        "wp_video": "Video",
        "wp_gif": "GIF",
        "wp_photo": "Ảnh",
        "wp_default": "Mặc định",
        "choose_from_photos": "Chọn từ Thư viện ảnh (Video / GIF / Ảnh)",
        "choose_from_files": "Chọn từ Tệp (MP4 / MOV / GIF)",
        "reset_wallpaper": "Khôi phục hình nền mặc định",
        "all_settings": "Tất cả cài đặt",

        // Widgets
        "widgets_gallery": "Thư viện Tiện ích",
        "widget_media": "Ảnh / GIF / Video ngắn",
        "widget_media_desc": "Hiển thị ảnh, ảnh động GIF hoặc video ngắn lặp lại.",
        "widget_weather": "Thời tiết",
        "widget_weather_desc": "Thời tiết trực tiếp, nhiệt độ và điều kiện hiện tại.",
        "widget_status": "Trạng thái ứng dụng",
        "widget_status_desc": "Số app đã cài, pop-up đang chạy, container & chứng chỉ.",
        "widget_clock": "Đồng hồ & Giờ",
        "widget_clock_desc": "Đồng hồ trực tiếp từng giây và ngày tháng kiểu iOS 18.",
        "widget_battery": "Pin & Bộ nhớ",
        "widget_battery_desc": "Vòng hiển thị pin thiết bị và dung lượng còn trống.",
        "widget_size_small": "Nhỏ",
        "widget_size_medium": "Vừa",
        "widget_scale": "Tỉ lệ hiển thị tiện ích",
        "widget_active_list": "Tiện ích đang hiển thị",
        "widget_pick_media": "Chọn ảnh / GIF / video",
        "widget_no_media": "Chạm để chọn Ảnh / GIF / Video",
        "status_apps": "Ứng dụng",
        "status_popups": "Pop-up",
        "status_containers": "Container",
        "status_cert_ok": "Chứng chỉ OK",
        "status_cert_missing": "Chưa có chứng chỉ",
        "weather_loading": "Đang cập nhật…",
        "weather_clear": "Quang đãng",
        "weather_cloudy": "Nhiều mây",
        "weather_rain": "Có mưa",
        "weather_storm": "Giông bão",
        "weather_fog": "Sương mù",
        "battery_title": "Pin",
        "storage_free": "Trống",

        // In-App Notifications
        "notifications_section": "Thông báo trong ứng dụng",
        "test_notification": "Thử gửi 1 thông báo",
        "test_stacked_notifications": "Thử gửi 3 thông báo xếp chồng",
        "now_label": "vừa xong",
        "notif_demo_single_body": "Hệ thống thông báo kiểu iOS trong app đang hoạt động mượt mà!",
        "notif_demo_1": "Đã cài xong IPA và sẵn sàng khởi chạy.",
        "notif_demo_2": "Vuốt sang phải để mở Thư viện ứng dụng & thư mục Bị ẩn.",
        "notif_demo_3": "Nhấn 2 lần vào app đang chạy ở thanh cạnh để xoá pop-up.",

        // Multitask Side Drawer
        "show_popup": "Hiện Pop-up",
        "minimize_popup": "Thu nhỏ Pop-up",
        "restore_popup": "Thu nhỏ khỏi toàn màn hình",
        "open_fullscreen": "Mở toàn màn hình",
        "close_popup": "Xoá Pop-up",
        "open_as_popup_action": "Mở dạng Pop-up"
    ]
}

func lcUI(_ key: String) -> String {
    LCUI18n.t(key)
}
