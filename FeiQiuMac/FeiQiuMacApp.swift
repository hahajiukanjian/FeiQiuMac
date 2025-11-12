//
//  FeiQiuMacApp.swift
//  FeiQiuMac
//
//  Created by 哈哈就看见 on 2025/11/12.
//

import SwiftUI

@main
struct FeiQiuMacApp: App {
    var body: some Scene {
        WindowGroup {
            UserListView()
        }
        .defaultSize(width: 900, height: 600)
    }
}
