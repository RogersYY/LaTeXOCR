//
//  KeychainStore.swift
//  LaTeXOCR
//
//  GitHub token 的存取。token 只保存在系统钥匙串，不写入 UserDefaults 或日志。
//

import Foundation
import Security

protocol TokenStore {
    func load() -> String?
    /// 返回是否保存成功。
    func save(_ token: String) -> Bool
    func delete()
}

struct KeychainStore: TokenStore {
    private let service = "com.yan.LaTeXOCR.github"
    private let account = "access-token"

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func save(_ token: String) -> Bool {
        delete()
        var query = baseQuery
        query[kSecValueData] = Data(token.utf8)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
