// 把常见图片类型的默认打开程序设为当前用户下的 PhotoViewer。
// 用法: swift scripts/set-default-app.swift [bundle-id]
// 说明: 调用 LaunchServices 的 LSSetDefaultRoleHandlerForContentType，
//       与 Finder「显示简介 → 更改全部」写的是同一份关联数据库。

import CoreServices
import Foundation

let bundleID = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "local.photoviewer"

// 只覆盖常见位图格式；RAW 等专业格式留给系统默认，避免误伤
let utis: [(String, String)] = [
    ("public.jpeg", "JPEG"),
    ("public.png", "PNG"),
    ("public.heic", "HEIC"),
    ("public.heif", "HEIF"),
    ("public.tiff", "TIFF"),
    ("com.compuserve.gif", "GIF"),
    ("com.microsoft.bmp", "BMP"),
    ("org.webmproject.webp", "WebP")
]

var failures = 0
for (uti, name) in utis {
    let status = LSSetDefaultRoleHandlerForContentType(uti as CFString, .all, bundleID as CFString)
    if status == 0 {
        print("ok    \(name.padding(toLength: 5, withPad: " ", startingAt: 0)) \(uti)")
    } else {
        failures += 1
        print("fail  \(name.padding(toLength: 5, withPad: " ", startingAt: 0)) \(uti)  OSStatus=\(status)")
    }
}

if failures > 0 {
    print("\n有 \(failures) 项失败。常见原因：应用未注册到 LaunchServices（先执行 ./scripts/build-app.sh release），或 bundle id 不匹配。")
    exit(1)
}
print("\n完成。可能需要重启 Finder 或注销一次才会在图标上立即生效。")
