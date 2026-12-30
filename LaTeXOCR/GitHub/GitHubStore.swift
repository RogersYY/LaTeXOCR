//
//  GitHubStore.swift
//  LaTeXOCR
//
//  GitHub 登录状态与贡献数据，供菜单栏、弹出面板和设置页共用；负责定时刷新。
//

import AppKit

@MainActor
final class GitHubStore: ObservableObject {
    enum Session: Equatable {
        case signedOut
        case requestingCode
        case waitingForApproval(DeviceCode)
        case signedIn
    }

    private static let refreshInterval: TimeInterval = 15 * 60
    private static let staleAfter: TimeInterval = 5 * 60

    @Published private(set) var session: Session = .signedOut
    @Published private(set) var login: String?
    @Published private(set) var history: ContributionHistory?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false
    /// 最近一次登录或刷新的出错原因，或数据不完整的说明。
    @Published private var lastProblem: String?
    @Published private var isTokenSaved = true

    private let clientID: String
    private let tokenStore: TokenStore
    private let transport: GitHubTransport
    private let sleep: GitHubSleep?
    private let now: () -> Date
    private let timeZone: () -> TimeZone

    private var token: String?
    /// 上次查到的未合并提交；查询失败时沿用，避免数字突然变小。
    private var unmergedCommits: [UnmergedCommit] = []
    /// 每次登录、取消或退出时加一；异步结果返回时编号已变，说明它已经过时。
    private var sessionID = 0
    private var signInTask: Task<Void, Never>?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(
        clientID: String = Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String ?? "",
        tokenStore: TokenStore = KeychainStore(),
        transport: @escaping GitHubTransport = GitHubHTTP.live,
        sleep: GitHubSleep? = nil,
        now: @escaping () -> Date = { Date() },
        timeZone: @escaping () -> TimeZone = { .autoupdatingCurrent }
    ) {
        self.clientID = clientID
        self.tokenStore = tokenStore
        self.transport = transport
        self.sleep = sleep
        self.now = now
        self.timeZone = timeZone
    }

    // MARK: 显示用数据

    var days: DayCalendar { DayCalendar(timeZone: timeZone()) }
    var today: String { days.day(of: now()) }
    var todayCount: Int? { history?.count(on: today) }
    var streak: Int? { history?.streak(today: today, using: days) }

    /// 需要告诉用户的问题，直接显示在界面上。
    var notice: String? {
        lastProblem ?? (isTokenSaved ? nil : "无法保存到钥匙串，重启后需要重新登录")
    }

    /// 图标旁的文字：未登录时为 nil；还没有今天的数据时为 "–"。
    var menuBarTitle: String? {
        guard session == .signedIn else { return nil }
        return todayCount.map(String.init) ?? "–"
    }

    // MARK: 启动

    /// 恢复登录并开始自动刷新：每 15 分钟、Mac 唤醒后、日期变化时。
    func start() {
        let refreshLater: @Sendable (Any) -> Void = { [weak self] _ in
            Task { @MainActor in
                // 先更新显示（跨天后今日数字变为“–”），再请求新数据
                self?.objectWillChange.send()
                await self?.refresh()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true, block: refreshLater)
        timer?.tolerance = 60
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refreshLater
            ),
            NotificationCenter.default.addObserver(
                forName: .NSCalendarDayChanged, object: nil, queue: .main, using: refreshLater
            ),
        ]
        Task { await restoreSession() }
    }

    func restoreSession() async {
        guard let saved = tokenStore.load() else { return }
        token = saved
        session = .signedIn
        await refresh()
    }

    // MARK: 登录与退出

    @discardableResult
    func signIn() -> Task<Void, Never> {
        reset()
        session = .requestingCode
        let task = Task { await performSignIn(sessionID: sessionID) }
        signInTask = task
        return task
    }

    func cancelSignIn() {
        reset()
    }

    func signOut() {
        tokenStore.delete()
        reset()
    }

    private func performSignIn(sessionID: Int) async {
        guard !clientID.isEmpty else {
            reset(notice: "缺少 GitHubClientID，请检查 Info.plist")
            return
        }
        var auth = GitHubAuth(clientID: clientID, transport: transport)
        if let sleep { auth.sleep = sleep }

        do {
            let code = try await auth.requestDeviceCode()
            guard sessionID == self.sessionID else { return }
            session = .waitingForApproval(code)

            let newToken = try await auth.waitForToken(code)
            guard sessionID == self.sessionID else { return }
            token = newToken
            session = .signedIn
            isTokenSaved = tokenStore.save(newToken)
            await refresh()
        } catch {
            guard sessionID == self.sessionID else { return }
            reset(notice: Self.describe(error))
        }
    }

    /// 回到未登录状态，并让所有进行中的请求作废。
    private func reset(notice: String? = nil) {
        sessionID += 1
        signInTask?.cancel()
        signInTask = nil
        token = nil
        login = nil
        history = nil
        lastUpdated = nil
        isRefreshing = false
        unmergedCommits = []
        isTokenSaved = true
        lastProblem = notice
        session = .signedOut
    }

    // MARK: 刷新

    /// 打开面板时调用：数据超过 5 分钟、不完整或上次出错时才刷新。
    func refreshIfStale() async {
        let isFresh = lastUpdated.map { now().timeIntervalSince($0) < Self.staleAfter } ?? false
        guard !isFresh || lastProblem != nil || todayCount == nil else { return }
        await refresh()
    }

    func refresh() async {
        guard let token, !isRefreshing else { return }
        let sessionID = sessionID
        let requestedDay = today
        isRefreshing = true

        do {
            let api = GitHubAPI(token: token, transport: transport, timeZone: timeZone())
            let calendar = try await api.fetchCalendar()
            let unmerged = try await fetchUnmerged(api, login: calendar.login)
            guard sessionID == self.sessionID else { return }
            login = calendar.login
            if let unmerged, unmerged.isComplete {
                unmergedCommits = unmerged.commits
                lastProblem = nil
            } else {
                unmergedCommits += unmerged?.commits ?? []
                lastProblem = "部分未合并的分支读取失败，数字可能不准确"
            }
            history = .merging(
                calendar: calendar.countsByDay, unmerged: unmergedCommits, today: requestedDay, using: days
            )
            lastUpdated = now()
        } catch {
            guard sessionID == self.sessionID else { return }
            if error as? GitHubError == .unauthorized {
                tokenStore.delete()
                reset(notice: Self.describe(error))
                return
            }
            lastProblem = Self.describe(error)
        }
        isRefreshing = false

        // 请求期间刚好跨过零点：再取一次新一天的数据
        if today != requestedDay { await refresh() }
    }

    /// 未合并分支查询失败时返回 nil，不影响显示 GitHub 日历的数字；token 失效则继续抛出。
    private func fetchUnmerged(_ api: GitHubAPI, login: String) async throws -> UnmergedCommits? {
        do {
            return try await api.fetchUnmergedCommits(login: login, since: now().addingTimeInterval(-366 * 24 * 3600))
        } catch GitHubError.unauthorized {
            throw GitHubError.unauthorized
        } catch {
            return nil
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? GitHubError)?.message ?? error.localizedDescription
    }
}
