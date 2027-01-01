import Foundation

extension BiliAPIClient {
    @discardableResult
    func repostToDynamic(
        target: BiliRepostTarget,
        rawText: String,
        alsoComment: Bool = false
    ) async throws -> DynamicRepostExecutionResult {
        let requestBody = try DynamicRepostComposerPolicy.buildCreateDynRequestBody(
            target: target, rawText: rawText)
        let (csrf, context) = try await requireInteractionCSRF()

        var request = try await makeRequest(
            base: baseURL,
            path: "/x/dynamic/feed/create/dyn",
            query: ["csrf": csrf, "platform": "web"],
            referer: target.refererURLString,
            cookieHeader: context.cookieHeader
        )
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(requestBody)

        let nonRetryingMutationPolicy = BiliNetworkRetryPolicy(
            label: "dynamic-repost", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0,
            jitterNanoseconds: 0, retryMethods: [])
        let (data, _) = try await data(
            for: request, priority: URLSessionTask.highPriority, retryPolicy: nonRetryingMutationPolicy)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }

        let response: BiliResponse<DynamicCreateRepostResponseData> = try await Self.decode(
            data, priority: URLSessionTask.highPriority)
        if response.code != 0 {
            throw BiliAPIError.api(
                code: response.code,
                message: DynamicRepostComposerPolicy.friendlyErrorMessage(
                    code: response.code, fallback: response.displayMessage ?? ""))
        }

        await DynamicFeedWarmCache.shared.clear()

        let createdID = response.payload?.dynIDStr?.trimmedNil
        guard alsoComment,
            let commentMessage = DynamicRepostComposerPolicy.normalizedCommentMessage(from: rawText),
            let destination = target.commentDestination
        else {
            return DynamicRepostExecutionResult(
                createdDynamicID: createdID,
                alsoCommentSucceeded: nil,
                alsoCommentErrorMessage: nil)
        }

        do {
            _ = try await addDynamicComment(
                oid: destination.oid,
                type: destination.type,
                message: commentMessage,
                syncToDynamic: false,
                referer: target.refererURLString
            )
            return DynamicRepostExecutionResult(
                createdDynamicID: createdID,
                alsoCommentSucceeded: true,
                alsoCommentErrorMessage: nil)
        } catch {
            return DynamicRepostExecutionResult(
                createdDynamicID: createdID,
                alsoCommentSucceeded: false,
                alsoCommentErrorMessage: error.localizedDescription)
        }
    }

    func deleteDynamic(
        dynamicID: String,
        type: String? = nil,
        ridStr: String? = nil
    ) async throws {
        let requestBody = try DynamicDeletionPolicy.buildRemoveRequestBody(
            dynamicID: dynamicID, type: type, ridStr: ridStr)
        let (csrf, context) = try await requireInteractionCSRF()

        var request = try await makeRequest(
            base: baseURL,
            path: "/x/dynamic/feed/operate/remove",
            query: ["platform": "web", "csrf": csrf],
            referer: "https://space.bilibili.com/",
            cookieHeader: context.cookieHeader
        )
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(requestBody)

        let nonRetryingMutationPolicy = BiliNetworkRetryPolicy(
            label: "dynamic-delete", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0,
            jitterNanoseconds: 0, retryMethods: [])
        let (data, _) = try await data(
            for: request, priority: URLSessionTask.highPriority, retryPolicy: nonRetryingMutationPolicy)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }

        let response: BiliResponse<DynamicJSONValue> = try await Self.decode(
            data, priority: URLSessionTask.highPriority)
        if response.code != 0 {
            throw BiliAPIError.api(
                code: response.code,
                message: DynamicDeletionPolicy.friendlyDeleteErrorMessage(
                    code: response.code, fallback: response.displayMessage ?? ""))
        }

        await DynamicFeedWarmCache.shared.clear()
        await MainActor.run {
            DynamicMutationBroadcast.postDeleted(dynamicID: requestBody.dynIDStr)
        }
    }
}
