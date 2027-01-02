import SwiftUI

struct ContentView: View {
    @StateObject private var store = LibraryStore()

    var body: some View {
        rootView()
            .environmentObject(store)
    }

    /// 【入口预留】将来第一层计算器伪装+密码解锁替换此处：
    /// 未解锁时显示计算器，输对密码才进 AlbumListView。
    /// 现在直接进第二层私密相册。
    @ViewBuilder
    private func rootView() -> some View {
        AlbumListView()
    }
}
