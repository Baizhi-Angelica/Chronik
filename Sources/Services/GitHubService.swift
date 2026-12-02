import Foundation

enum GitHubAPIError: LocalizedError {
    case missingToken
    case invalidURL
    case httpError(status: Int, message: String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "尚未配置 GitHub 令牌（PAT），请先点击右上角设置完成连接。"
        case .invalidURL:
            return "仓库配置地址无效，请检查 Owner / Repo 名称。"
        case .httpError(let status, let message):
            if status == 401 {
                return "GitHub 令牌无效或已过期（401），请重新配置。"
            }
            if status == 403 {
                return "权限不足（403）：请确认令牌已授予该仓库的 Contents 读写权限。\(message)"
            }
            if status == 404 {
                return "未找到目标仓库或分支（404）：请检查仓库名或令牌的 Repository 访问范围。"
            }
            if status == 409 || status == 422 {
                return "提交冲突或参数校验失败（\(status)）：\(message)"
            }
            return "GitHub 请求失败（HTTP \(status)）：\(message)"
        case .decodingFailed(let detail):
            return "解析 GitHub 返回数据失败：\(detail)"
        }
    }
}

struct AtomicFileChange {
    enum Action {
        case upsertBinary(Data)
        case upsertText(String)
        case delete
    }
    let path: String
    let action: Action
}

struct WorkflowRunSummary: Equatable {
    let id: Int
    let status: String       // queued, in_progress, completed
    let conclusion: String?  // success, failure, cancelled, nil
    let headSHA: String
    let htmlURL: String?
}

final class GitHubService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 180
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
    }

    // MARK: - Auth Verification

    func verifyConnection(token: String, config: RepoConfig) async throws -> ConnectedUser {
        let userJSON = try await requestJSON(
            method: "GET",
            path: "/user",
            token: token
        )
        let login = (userJSON["login"] as? String) ?? "unknown"
        let name = userJSON["name"] as? String

        let repoJSON = try await requestJSON(
            method: "GET",
            path: "/repos/\(config.owner)/\(config.repo)",
            token: token
        )
        let permissions = repoJSON["permissions"] as? [String: Any]
        let canPush = (permissions?["push"] as? Bool) ?? false

        return ConnectedUser(login: login, name: name, hasPushAccess: canPush)
    }

    // MARK: - Content & Directory Inspection

    /// Lists all `content/YYYY.md` years available in the repo.
    func fetchAvailableYears(token: String?, config: RepoConfig) async throws -> [Int] {
        let items = try await requestJSONArray(
            method: "GET",
            path: "/repos/\(config.owner)/\(config.repo)/contents/content?ref=\(config.branch)",
            token: token
        )

        var years: [Int] = []
        for item in items {
            guard let name = item["name"] as? String,
                  name.hasSuffix(".md"),
                  name.count == 7,
                  let year = Int(name.prefix(4)) else {
                continue
            }
            years.append(year)
        }
        return years.sorted(by: >)
    }

    /// Fetches a single file's UTF-8 text at a given git ref (branch or commit SHA). Returns `nil` if 404.
    func fetchFileText(path: String, ref: String, token: String?, config: RepoConfig) async throws -> String? {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")

        do {
            let json = try await requestJSON(
                method: "GET",
                path: "/repos/\(config.owner)/\(config.repo)/contents/\(encodedPath)?ref=\(ref)",
                token: token
            )
            if let base64 = json["content"] as? String {
                let cleaned = base64.replacingOccurrences(of: "\n", with: "")
                if let data = Data(base64Encoded: cleaned),
                   let text = String(data: data, encoding: .utf8) {
                    return text
                }
            }
            // Fallback for >1MB files using download_url
            if let downloadURLString = json["download_url"] as? String,
               let url = URL(string: downloadURLString) {
                var req = URLRequest(url: url)
                if let token, !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
                let (data, _) = try await session.data(for: req)
                return String(data: data, encoding: .utf8)
            }
            return nil
        } catch GitHubAPIError.httpError(let status, _) where status == 404 {
            return nil
        }
    }

    /// Lists existing filenames under `public/images/YYYY` to prevent filename collisions. Returns empty set if folder doesn't exist yet.
    func fetchImageNames(year: Int, ref: String, token: String?, config: RepoConfig) async throws -> Set<String> {
        do {
            let items = try await requestJSONArray(
                method: "GET",
                path: "/repos/\(config.owner)/\(config.repo)/contents/public/images/\(year)?ref=\(ref)",
                token: token
            )
            let names = items.compactMap { $0["name"] as? String }
            return Set(names)
        } catch GitHubAPIError.httpError(let status, _) where status == 404 {
            return []
        }
    }

    // MARK: - Git Data API (Single Atomic Multi-File Commit)

    func fetchHeadCommitSHA(token: String, config: RepoConfig) async throws -> (commitSHA: String, treeSHA: String) {
        let refJSON = try await requestJSON(
            method: "GET",
            path: "/repos/\(config.owner)/\(config.repo)/git/ref/heads/\(config.branch)",
            token: token
        )
        guard let object = refJSON["object"] as? [String: Any],
              let commitSHA = object["sha"] as? String else {
            throw GitHubAPIError.decodingFailed("无法读取分支 HEAD SHA")
        }

        let commitJSON = try await requestJSON(
            method: "GET",
            path: "/repos/\(config.owner)/\(config.repo)/git/commits/\(commitSHA)",
            token: token
        )
        guard let tree = commitJSON["tree"] as? [String: Any],
              let treeSHA = tree["sha"] as? String else {
            throw GitHubAPIError.decodingFailed("无法读取提交 Tree SHA")
        }

        return (commitSHA, treeSHA)
    }

    func commitAtomically(
        changes: [AtomicFileChange],
        parentCommitSHA: String,
        baseTreeSHA: String,
        message: String,
        token: String,
        config: RepoConfig,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        var treeEntries: [[String: Any]] = []

        for change in changes {
            switch change.action {
            case .upsertBinary(let data):
                let fileName = (change.path as NSString).lastPathComponent
                onProgress("上传图片 \(fileName)…")
                let blobSHA = try await createBlob(
                    base64Content: data.base64EncodedString(),
                    encoding: "base64",
                    token: token,
                    config: config
                )
                treeEntries.append([
                    "path": change.path,
                    "mode": "100644",
                    "type": "blob",
                    "sha": blobSHA
                ])

            case .upsertText(let text):
                onProgress("写入 \(change.path)…")
                let blobSHA = try await createBlob(
                    base64Content: text,
                    encoding: "utf-8",
                    token: token,
                    config: config
                )
                treeEntries.append([
                    "path": change.path,
                    "mode": "100644",
                    "type": "blob",
                    "sha": blobSHA
                ])

            case .delete:
                onProgress("移除 \(change.path)…")
                treeEntries.append([
                    "path": change.path,
                    "mode": "100644",
                    "type": "blob",
                    "sha": NSNull()
                ])
            }
        }

        onProgress("生成提交记录…")
        let newTreeJSON = try await requestJSON(
            method: "POST",
            path: "/repos/\(config.owner)/\(config.repo)/git/trees",
            token: token,
            body: [
                "base_tree": baseTreeSHA,
                "tree": treeEntries
            ]
        )
        guard let newTreeSHA = newTreeJSON["sha"] as? String else {
            throw GitHubAPIError.decodingFailed("创建 Git Tree 失败")
        }

        let newCommitJSON = try await requestJSON(
            method: "POST",
            path: "/repos/\(config.owner)/\(config.repo)/git/commits",
            token: token,
            body: [
                "message": message,
                "tree": newTreeSHA,
                "parents": [parentCommitSHA]
            ]
        )
        guard let newCommitSHA = newCommitJSON["sha"] as? String else {
            throw GitHubAPIError.decodingFailed("创建 Git Commit 失败")
        }

        onProgress("推送到 \(config.branch)…")
        _ = try await requestJSON(
            method: "PATCH",
            path: "/repos/\(config.owner)/\(config.repo)/git/refs/heads/\(config.branch)",
            token: token,
            body: [
                "sha": newCommitSHA,
                "force": false
            ]
        )

        return newCommitSHA
    }

    private func createBlob(
        base64Content: String,
        encoding: String,
        token: String,
        config: RepoConfig
    ) async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            path: "/repos/\(config.owner)/\(config.repo)/git/blobs",
            token: token,
            body: [
                "content": base64Content,
                "encoding": encoding
            ]
        )
        guard let sha = json["sha"] as? String else {
            throw GitHubAPIError.decodingFailed("上传 Blob 未返回 SHA")
        }
        return sha
    }

    // MARK: - Actions Deployment Polling

    func fetchWorkflowRun(forCommitSHA commitSHA: String, token: String?, config: RepoConfig) async -> WorkflowRunSummary? {
        guard let json = try? await requestJSON(
            method: "GET",
            path: "/repos/\(config.owner)/\(config.repo)/actions/runs?branch=\(config.branch)&per_page=5",
            token: token
        ),
              let runs = json["workflow_runs"] as? [[String: Any]] else {
            return nil
        }

        for run in runs {
            guard let headSHA = run["head_sha"] as? String,
                  headSHA == commitSHA,
                  let id = run["id"] as? Int,
                  let status = run["status"] as? String else {
                continue
            }
            return WorkflowRunSummary(
                id: id,
                status: status,
                conclusion: run["conclusion"] as? String,
                headSHA: headSHA,
                htmlURL: run["html_url"] as? String
            )
        }
        return nil
    }

    // MARK: - Low-level HTTP Helpers

    private func buildRequest(
        method: String,
        path: String,
        token: String?,
        body: [String: Any]? = nil
    ) throws -> URLRequest {
        guard let url = URL(string: "https://api.github.com\(path)") else {
            throw GitHubAPIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Chronik-iPadOS/1.0", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        return request
    }

    private func requestJSON(
        method: String,
        path: String,
        token: String?,
        body: [String: Any]? = nil
    ) async throws -> [String: Any] {
        let req = try buildRequest(method: method, path: path, token: token, body: body)
        let (data, response) = try await session.data(for: req)
        try validateHTTP(data: data, response: response)
        guard let dict = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw GitHubAPIError.decodingFailed("响应不是 JSON 对象")
        }
        return dict
    }

    private func requestJSONArray(
        method: String,
        path: String,
        token: String?
    ) async throws -> [[String: Any]] {
        let req = try buildRequest(method: method, path: path, token: token)
        let (data, response) = try await session.data(for: req)
        try validateHTTP(data: data, response: response)
        guard let arr = try JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] else {
            throw GitHubAPIError.decodingFailed("响应不是 JSON 数组")
        }
        return arr
    }

    private func validateHTTP(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            var message = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            if let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
               let apiMsg = json["message"] as? String {
                message = apiMsg
            }
            throw GitHubAPIError.httpError(status: http.statusCode, message: message)
        }
    }
}
