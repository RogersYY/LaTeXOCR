//
//  LaTeXOCRApp.swift
//  LaTeXOCR
//
//  Created by 颜家俊 on 2024/10/20.
//


import SwiftUI

@main
struct LaTeXOCRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene{
        Settings{
            SettingsView(githubStore: appDelegate.githubStore)
        }
    }
//    var body: some Scene {
//        WindowGroup {
//            ContentView()
//        }
//    }
}
