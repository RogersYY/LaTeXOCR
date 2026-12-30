//
//  GitHubAPI.swift
//  LaTeXOCR
//
//  读取 GitHub 贡献日历，以及已推送但还没进入默认分支的提交（GitHub 日历不统计这些提交）。
//

import Foundation

struct ContributionCalendar: Equatable {
    let login: String
    let countsByDay: [String: Int]
}

struct UnmergedCommits: Equatable {
    let commits: [UnmergedCommit]
    /// 有分支查询失败时为 false，此时次数可能偏少。
    let isComplete: Bool
}

struct GitHubAPI {
    private static let endpoint = URL(string: "https://api.github.com/graphql")!
    /// 每个请求比较的分支数，避免单个请求过大而超时。
    private static let batchSize = 20
    /// 每个仓库最多检查的分支数，取最近更新的。
    private static let branchesPerRepository = 20

    let token: String
    var transport: GitHubTransport = GitHubHTTP.live
    var timeZone: TimeZone = .current

    // MARK: 贡献日历

    private static let calendarQuery = """
    { viewer { login contributionsCollection { contributionCalendar { weeks {
      contributionDays { date contributionCount }
    } } } } }
    """

    private struct CalendarData: Decodable {
        struct Viewer: Decodable {
            let login: String
            let contributionsCollection: Collection
        }
        struct Collection: Decodable { let contributionCalendar: Calendar }
        struct Calendar: Decodable { let weeks: [Week] }
        struct Week: Decodable { let contributionDays: [Day] }
        struct Day: Decodable {
            let date: String
            let contributionCount: Int
        }
        let viewer: Viewer
    }

    /// 近一年每天的贡献次数。
    func fetchCalendar() async throws -> ContributionCalendar {
        let reply: Reply<CalendarData> = try await query(Self.calendarQuery)
        let days = reply.data.viewer.contributionsCollection.contributionCalendar.weeks.flatMap(\.contributionDays)
        return ContributionCalendar(
            login: reply.data.viewer.login,
            countsByDay: Dictionary(days.map { ($0.date, $0.contributionCount) }, uniquingKeysWith: max)
        )
    }

    // MARK: 未合并分支

    private static let branchesQuery = """
    { viewer { repositories(first: 20, ownerAffiliations: [OWNER, COLLABORATOR], isFork: false,
                            orderBy: {field: PUSHED_AT, direction: DESC}) { nodes {
      id
      defaultBranchRef { name target { oid } }
      refs(refPrefix: "refs/heads/", first: 100) { nodes {
        name target { oid ... on Commit { committedDate } }
      } }
    } } } }
    """

    private struct BranchesData: Decodable {
        struct Viewer: Decodable { let repositories: Nodes<Repository> }
        struct Repository: Decodable {
            let id: String
            let defaultBranchRef: Ref?
            let refs: Nodes<Ref>?
        }
        struct Ref: Decodable {
            let name: String
            let target: Target?
        }
        struct Target: Decodable {
            let oid: String
            let committedDate: Date?
        }
        let viewer: Viewer
    }

    private struct ComparedRepository: Decodable {
        struct Ref: Decodable { let compare: Comparison? }
        struct Comparison: Decodable { let commits: Nodes<Commit> }
        struct Commit: Decodable {
            let oid: String
            let authoredDate: Date
            let author: Author?
        }
        struct Author: Decodable { let user: User? }
        struct User: Decodable { let login: String }
        let defaultBranchRef: Ref?
    }

    private struct Branch {
        let repositoryID: String
        let name: String
    }

    /// 查询 login 在未合并分支上的提交；since 之前就没有更新过的分支不再检查。
    func fetchUnmergedCommits(login: String, since: Date) async throws -> UnmergedCommits {
        let reply: Reply<BranchesData> = try await query(Self.branchesQuery)
        let branches = reply.data.viewer.repositories.items.flatMap { unmergedBranches(of: $0, since: since) }

        var commits: [UnmergedCommit] = []
        var isComplete = !reply.hasErrors
        for start in stride(from: 0, to: branches.count, by: Self.batchSize) {
            let batch = Array(branches[start..<min(start + Self.batchSize, branches.count)])
            let compared: Reply<[String: ComparedRepository?]>
            do {
                compared = try await compare(batch)
            } catch let error as GitHubError where error != .unauthorized {
                // 一批失败不影响其他批次
                isComplete = false
                continue
            }
            isComplete = isComplete && !compared.hasErrors
            commits += compared.data.values
                .flatMap { $0?.defaultBranchRef?.compare?.commits.items ?? [] }
                .filter { $0.author?.user?.login == login }
                .map { UnmergedCommit(oid: $0.oid, authoredAt: $0.authoredDate) }
        }
        return UnmergedCommits(commits: commits, isComplete: isComplete)
    }

    private func unmergedBranches(of repository: BranchesData.Repository, since: Date) -> [Branch] {
        guard let main = repository.defaultBranchRef else { return [] }
        let candidates = (repository.refs?.items ?? []).compactMap { ref -> (name: String, updatedAt: Date)? in
            // gh-pages 上的提交 GitHub 已经统计过
            guard ref.name != main.name, ref.name != "gh-pages",
                  let target = ref.target, target.oid != main.target?.oid,
                  let committed = target.committedDate, committed >= since else { return nil }
            return (ref.name, committed)
        }
        // GitHub 不支持按提交时间给分支排序，只能取回后自己排
        return candidates
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(Self.branchesPerRepository)
            .map { Branch(repositoryID: repository.id, name: $0.name) }
    }

    /// 一次请求比较多个分支；分支名作为变量传入，不拼进查询语句。
    private func compare(_ branches: [Branch]) async throws -> Reply<[String: ComparedRepository?]> {
        var variables: [String: String] = [:]
        var parameters: [String] = []
        var fields: [String] = []
        for (index, branch) in branches.enumerated() {
            variables["r\(index)"] = branch.repositoryID
            variables["h\(index)"] = "refs/heads/\(branch.name)"
            parameters.append("$r\(index): ID!, $h\(index): String!")
            fields.append("b\(index): node(id: $r\(index)) { ...unmerged\(index) }")
        }
        let fragments = branches.indices.map { index in
            """
            fragment unmerged\(index) on Repository { defaultBranchRef { compare(headRef: $h\(index)) {
              commits(last: 100) { nodes { oid authoredDate author { user { login } } } }
            } } }
            """
        }
        return try await query(
            "query(\(parameters.joined(separator: ", "))) { \(fields.joined(separator: "\n")) }\n"
                + fragments.joined(separator: "\n"),
            variables: variables
        )
    }

    // MARK: 请求与解析

    /// GraphQL 列表；单个元素无权访问时 GitHub 会返回 null。
    private struct Nodes<Element: Decodable>: Decodable {
        let nodes: [Element?]?
        var items: [Element] { (nodes ?? []).compactMap { $0 } }
    }

    private struct Envelope<Payload: Decodable>: Decodable {
        struct Failure: Decodable { let message: String }
        let data: Payload?
        let errors: [Failure]?
    }

    private struct Reply<Payload> {
        let data: Payload
        let hasErrors: Bool
    }

    private func query<Payload: Decodable>(
        _ query: String, variables: [String: String] = [:]
    ) async throws -> Reply<Payload> {
        let data = try await GitHubHTTP.post(
            Self.endpoint,
            json: ["query": query, "variables": variables],
            // GitHub 按 Time-Zone 决定“今天”是哪一天，缺省时按 UTC
            headers: ["Authorization": "Bearer \(token)", "Time-Zone": timeZone.identifier],
            transport: transport
        )
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let envelope = try? decoder.decode(Envelope<Payload>.self, from: data) else {
            throw GitHubError.invalidResponse
        }
        guard let payload = envelope.data else {
            throw envelope.errors?.first.map { GitHubError.server($0.message) } ?? GitHubError.invalidResponse
        }
        return Reply(data: payload, hasErrors: !(envelope.errors ?? []).isEmpty)
    }
}
