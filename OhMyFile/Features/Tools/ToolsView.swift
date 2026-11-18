//
//  ToolsView.swift
//  OhMyFile
//
//  工具页：格式转换等工具入口。
//

import SwiftUI

struct ToolsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Conversion") {
                    NavigationLink {
                        FormatConversionView()
                    } label: {
                        Label("Format Conversion", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            .navigationTitle("Tools")
        }
    }
}
