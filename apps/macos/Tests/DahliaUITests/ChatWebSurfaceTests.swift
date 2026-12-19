import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import DahliaFoundation
    import Testing
    import WebKit

    @MainActor
    struct ChatWebSurfaceTests {

        @Test func markdownEvidenceUsesAgentRelativeLinksInTheNativeSurface() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let link = try #require(AgentLink(directory: "analyst", filePath: "work/Accounts/Aster/README.md"))
            harness.coordinator.parent = ChatWebSurface(
                resourceLocator: .testApplication, contentID: "evidence", rows: [Self.assistant("# Evidence\n\n[Meeting](evidence/meeting.md)")],
                linkBaseURL: link.url, scrollToTopOnReset: true
            )
            harness.coordinator.contentDidChange()
            #expect(await harness.waitFor("document.querySelector('h1')?.textContent === 'Evidence'"))
            #expect(await harness
                .waitFor("document.querySelector('a')?.href === 'dahlia://agents/analyst/view/work/Accounts/Aster/evidence/meeting.md'"))
        }

        // MARK: Rows

        @Test
        func contextDividersNameTheMeetingDraftProjectOrClearedContext() {
            let meetingID = UUID.v7()
            let items: [ChatConversationItem] = [
                .contextDivider(id: "a", context: .meeting(id: meetingID, name: "Planning", calendarEvent: nil)),
                .contextDivider(id: "b", context: .meetingDraft(id: nil, name: "", calendarEvent: nil)),
                .contextDivider(id: "c", context: .project(id: .v7(), name: "Customer/Project", description: "Facts")),
                .contextDivider(id: "d", context: nil),
            ]
            let rows = ChatWebRowBuilder().rows(for: items)
            #expect(rows == [
                .divider(.init(id: "context-a", title: "Planning", icon: "meeting", meetingID: meetingID.uuidString)),
                .divider(.init(id: "context-b", title: L10n.chatMeetingDraft(L10n.newMeeting), icon: "meeting")),
                .divider(.init(id: "context-c", title: "Customer/Project", icon: "project")),
                .divider(.init(id: "context-d", title: L10n.noMeetingSelected, icon: "project")),
            ])
        }

        @Test
        func userRowsShowReferencesAsBadgesAndCopyTheNamedText() throws {
            let meetingID = UUID.v7()
            let image = ChatImageAttachment(data: Data([1, 2, 3]), mimeType: "image/png")
            let text = ChatMeetingReference.serializedText(referenceIDs: [meetingID], draft: "Summarize it")
            let message = ChatMessage(role: .user, text: text, images: [image], timestamp: Date(timeIntervalSince1970: 0))
            let builder = ChatWebRowBuilder(meetingNamesByID: [meetingID: "Weekly"])
            guard case let .user(row) = try #require(builder.rows(for: [.message(message)]).first) else {
                Issue.record("Expected a user row")
                return
            }
            #expect(row.text == "Summarize it")
            #expect(row.references == [.init(id: meetingID.uuidString, name: "Weekly")])
            #expect(row.copy == "Weekly Summarize it")
            #expect(row.images == [ChatWebRow.imageURL(image.id)])
            #expect(row.time != nil)
        }

        @Test
        func assistantRowsHideTheirFooterWhileStreamingAndCountTools() throws {
            let tools = [
                ChatToolActivity(name: "read", status: .succeeded, detail: "a.txt"),
                ChatToolActivity(name: "bash", status: .failed),
            ]
            var message = ChatMessage(role: .assistant, text: "Answer", isStreaming: true, toolActivities: tools, timestamp: .now)
            let builder = ChatWebRowBuilder()
            guard case let .assistant(streaming) = try #require(builder.rows(for: [.message(message)]).first) else {
                Issue.record("Expected an assistant row")
                return
            }
            #expect(streaming.copy == nil && streaming.time == nil)
            #expect(streaming.toolsTitle == L10n.chatToolUseCount(2))
            #expect(streaming.tools.map(\.title) == ["read a.txt", "bash"])
            #expect(streaming.tools.map(\.failed) == [nil, tools[1].text])
            message.isStreaming = false
            guard case let .assistant(finished) = try #require(builder.rows(for: [.message(message)]).first) else { return }
            #expect(finished.copy == "Answer")
            #expect(finished.time != nil)
        }

        @Test
        func relatedThreadsCarryTheirApprovalsAndDisableOnesBeingDecided() throws {
            let request = ChatApprovalRequest(
                id: "approval", kind: .commandExecution, command: "ls", cwd: "/tmp",
                actions: [.allowOnce, .allowSimilarCommands(amendment: ["ls"]), .deny]
            )
            let thread = ChatThreadSummary(id: "child", title: "Child", updatedAt: .now, status: "waitingForUser")
            let state = ChatRuntimeState(threadID: "child", accountID: "local", turnID: .v7(), approvals: [request])
            let item = ChatConversationItem.relatedThreads(messageID: "m", threads: [thread])
            var builder = ChatWebRowBuilder(runtimeStates: [state])
            guard case let .threads(row) = try #require(builder.rows(for: [item]).first),
                  let card = row.threads.first?.approvals.first else {
                Issue.record("Expected a thread with an approval")
                return
            }
            #expect(row.header == nil)
            #expect(row.threads.first?.status == "waiting")
            #expect(row.threads.first?.statusLabel == L10n.chatRunStatus("waitingForUser"))
            #expect(row.threads.first?.trailing == L10n.chatThreadWaitingShort)
            #expect(card.sections == [.init(code: "ls", detail: "/tmp")])
            #expect(card.deny == L10n.chatApprovalDeny)
            // The one-time approval comes last, at the trailing edge.
            #expect(card.actions.map(\.label) == [L10n.chatApprovalAllowSimilarCommands, L10n.chatApprovalAllowOnce])
            #expect(card.actions.map(\.primary) == [false, true])
            #expect(card.enabled)
            #expect(request.decision(forActionIndex: -1) == request.rejectionDecision)
            #expect(request.decision(forActionIndex: 1) == ChatApprovalAction.allowOnce.decision)
            #expect(request.decision(forActionIndex: 2) == nil)
            builder.deciding = ["approval"]
            guard case let .threads(deciding) = try #require(builder.rows(for: [item]).first) else { return }
            #expect(deciding.threads.first?.approvals.first?.enabled == false)
        }

        @Test
        func finishedRunsBecomeAWorkRowWithItsStepsAndAnAgentAvatar() throws {
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "Agent", directory: "agent", avatar: AgentAvatar.mascot("H1"), color: "#b3dbf4",
                createdAt: .now, updatedAt: .now
            )
            let steps = [ChatMessage(id: "step", role: .assistant, text: "Looking", reasoning: "Plan")]
            let builder = ChatWebRowBuilder(agent: agent)
            guard case let .work(row) = try #require(builder.rows(for: [.work(id: "answer", messages: steps, duration: 5)]).first) else {
                Issue.record("Expected a work row")
                return
            }
            #expect(row.title == L10n.chatWorkedFor(5))
            #expect(row.avatar == .init(url: ChatWebRow.avatarURL(agent.avatar), color: "#b3dbf4"))
            guard case let .assistant(step) = try #require(row.steps.first) else { return }
            // Steps have no footer of their own.
            #expect(step.id == "step-step" && step.copy == nil && step.reasoning == "Plan")
        }

        // MARK: Navigation

        @Test
        func onlyTheBundledPageLoadsAndClickedLinksOpenOutside() throws {
            let page = try #require(URL(string: "file:///tmp/chat-surface.html"))
            let web = try #require(URL(string: "https://example.com"))
            let canvas = MeetingCanvasLink.url(meetingID: .v7())
            let script = try #require(URL(string: "javascript:alert(1)"))
            #expect(ChatWebSurface.decision(url: page, isMainFrame: true, isLinkClick: false) == .allow)
            #expect(ChatWebSurface.decision(url: page, isMainFrame: true, isLinkClick: true) == .cancel)
            #expect(ChatWebSurface.decision(url: web, isMainFrame: true, isLinkClick: false) == .cancel)
            #expect(ChatWebSurface.decision(url: web, isMainFrame: true, isLinkClick: true) == .open(web))
            #expect(ChatWebSurface.decision(url: canvas, isMainFrame: true, isLinkClick: true) == .open(canvas))
            #expect(ChatWebSurface.decision(url: script, isMainFrame: true, isLinkClick: true) == .cancel)
        }

        @Test
        func chatAndAgentPromptsSayRepliesRenderAsCommonMark() {
            #expect(ChatPrompts.systemPrompt.contains(ChatPrompts.markdownRule))
            #expect(ChatSessionEngine.botSystemPrompt(name: "Agent").contains(ChatPrompts.markdownRule))
        }

        // MARK: Page

        @Test(arguments: [false, true])
        func resetsOpenFilesAtTheTopAndConversationsAtTheBottom(filePreview: Bool) async throws {
            let harness = Harness(rendersAllRows: true)
            defer { harness.stop() }
            for name in ["Initial", "Reopened"] {
                let markdown = "# \(name)\n\n" + String(repeating: "Paragraph.\n\n", count: 100)
                harness.show([Self.assistant(markdown)], contentID: name, scrollToTopOnReset: filePreview)
                #expect(await harness.waitFor("document.querySelector('.markdown h1')?.textContent === '\(name)'"))
                let position = filePreview
                    ? "s.scrollTop === 0"
                    : "s.scrollHeight - s.scrollTop - s.clientHeight < 2"
                let reachedPosition = await harness.waitFor("""
                (() => { const s = document.scrollingElement; return s.scrollHeight > s.clientHeight && \(position); })()
                """)
                let viewport = try await harness.webView.evaluateJavaScript("""
                (() => { const s = document.scrollingElement; return [s.scrollTop, s.scrollHeight, s.clientHeight]; })()
                """)
                #expect(reachedPosition, "\(name): \(String(describing: viewport))")
            }
        }

        @Test
        func streamingReplacesOnlyTheChangedBlockAndAStalledPageRecovers() async throws {
            let harness = Harness()
            defer { harness.stop() }
            harness.show([Self.assistant("Intro paragraph.\n\n- one")])
            #expect(await harness.waitFor("document.querySelectorAll('.markdown li').length === 1"))
            _ = try await harness.webView.evaluateJavaScript("document.querySelector('.markdown .md-block').dataset.kept = 'yes'; true")

            harness.show([Self.assistant("Intro paragraph.\n\n- one\n- two")])
            #expect(await harness.waitFor("document.querySelectorAll('.markdown li').length === 2"))
            // The unchanged first block is the same element, so its layout and selection survive.
            #expect(await harness.waitFor("document.querySelector('.markdown .md-block').dataset.kept === 'yes'"))

            // A page that never reports a frame is reloaded, and the reload receives every row again.
            harness.enableResponseTimeout()
            _ = try await harness.webView.evaluateJavaScript("window.dahliaChat.apply = () => {}; true")
            harness.show([Self.assistant("Recovered"), .notice(.init(id: "n", text: "Notice", level: "info"))])
            #expect(await harness.waitFor("document.querySelectorAll('#rows > .row').length === 2 && document.body.innerText.includes('Recovered')"))
        }

        @Test
        func streamingBodyKeepsExpandedReasoningSelectionAndToolScroll() async throws {
            let harness = Harness(reordersToolKeys: true)
            defer { harness.stop() }
            func row(
                _ markdown: String,
                reasoning: String = "A thought to select",
                output: String = String(repeating: "Output line\n", count: 100)
            ) -> ChatWebRow {
                .assistant(.init(
                    id: "a", markdown: markdown, reasoning: reasoning, reasoningTitle: "Reasoning",
                    tools: [.init(title: "read", output: output)]
                ))
            }
            harness.show([row("First")])
            #expect(await harness.waitFor("document.querySelector('.reasoning button') !== null"))
            _ = try await harness.webView.evaluateJavaScript("""
            document.querySelector('.reasoning button').click();
            document.querySelector('.tools button').click();
            const thought = document.querySelector('.reasoning .markdown');
            thought.dataset.kept = 'yes';
            const range = document.createRange();
            range.selectNodeContents(thought);
            window.chatSelectionRange = range;
            window.getSelection().removeAllRanges();
            window.getSelection().addRange(range);
            const output = document.querySelector('.payload .output');
            output.dataset.kept = 'yes';
            output.scrollTop = 80;
            true
            """)
            harness.show([row("First and more")])
            #expect(await harness.waitFor("document.querySelector('.assistant > .markdown').textContent.includes('and more')"))
            #expect(try await harness.webView.evaluateJavaScript("document.querySelector('.reasoning .markdown').dataset.kept") as? String == "yes")
            // Other window tests can take app focus; the live selection range must keep its original text anchors.
            let selected = try await harness.webView.evaluateJavaScript("window.chatSelectionRange.toString()") as? String
            #expect(selected?.contains("A thought to select") == true)
            #expect(try await harness.webView.evaluateJavaScript("document.querySelector('.payload .output').dataset.kept") as? String == "yes")
            #expect(try await harness.webView.evaluateJavaScript("document.querySelector('.payload .output').scrollTop") as? Int == 80)
            harness.show([row("Done", reasoning: "Updated thought", output: "Updated output")])
            #expect(await harness.waitFor("""
            document.querySelector('.reasoning .markdown').textContent.includes('Updated thought') &&
            document.querySelector('.payload .output').textContent === 'Updated output'
            """))
            _ = try await harness.webView.evaluateJavaScript("document.querySelector('.tools button').click(); true")
            #expect(await harness.waitFor("document.querySelector('.payload') === null"))
        }

        @Test
        func approvalButtonsAndThreadRowsReachTheApp() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var actions: [ChatWebSurface.Action] = []
            let approval = ChatWebRow.Approval(
                id: "request", title: "Run", sections: [.init(code: "ls")], enabled: true, deny: "Deny",
                actions: [.init(label: "Allow", primary: true)]
            )
            let thread = ChatWebRow.RelatedThread(
                id: "child", title: "Child", detail: "", status: "waiting", statusLabel: L10n.chatRunStatus("waitingForUser"),
                trailing: "", stoppable: true, approvals: [approval]
            )
            harness.show([.threads(.init(id: "threads", threads: [thread], notification: false))]) { actions.append($0) }
            #expect(await harness.waitFor("document.querySelector('[data-action=decide]') !== null"))
            _ = try await harness.webView.evaluateJavaScript("""
            document.querySelector('.approval-allow [data-action=decide]').click();
            document.querySelector('[data-action=open-thread]').click();
            document.querySelector('[data-action=stop-thread]').click();
            true
            """)
            #expect(await pollUntil { actions.count == 3 })
            #expect(actions == [.decide(thread: "child", request: "request", action: 0), .openThread("child"), .stopThread("child")])
        }

        @Test
        func attachedImagesLoadThroughTheAppScheme() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let png = try #require(NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
                NSColor.red.setFill()
                rect.fill()
                return true
            }.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
            let image = ChatImageAttachment(data: png, mimeType: "image/png")
            harness.show([.user(.init(id: "u", text: "Look", images: [ChatWebRow.imageURL(image.id)], references: []))], images: [image.id: image])
            #expect(await harness
                .waitFor(
                    "(() => { const image = document.querySelector('.images img'); return image !== null && image.complete && image.naturalWidth === 4; })()"
                ))
            #expect(try await harness.webView.evaluateJavaScript("document.querySelector('.images img').alt") as? String == L10n.chatAttachedImage)
        }

        @Test
        func missingImagesAndFailureStatesKeepTheirAccessibleLabels() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let status = L10n.chatRunStatus("failed")
            let failure = L10n.chatToolFailed("read")
            let thread = ChatWebRow.RelatedThread(
                id: "child", title: "Child", detail: "", status: "failed", statusLabel: status,
                trailing: "2s", stoppable: false, approvals: []
            )
            harness.show([
                .user(.init(id: "u", text: "", images: [ChatWebRow.imageURL(.v7())], references: [])),
                .assistant(.init(id: "a", markdown: "", reasoningTitle: "", tools: [.init(title: "read", failed: failure)])),
                .threads(.init(id: "t", threads: [thread], notification: false)),
            ])
            // complete can become true before WebKit delivers the queued error event.
            #expect(await harness.waitFor("""
            (() => {
                const image = document.querySelector('.images img');
                return image?.complete === true && image.naturalWidth === 0 && image.alt === window.chatLastUpdate.strings.imageUnavailable;
            })()
            """))
            #expect(try await harness.webView.evaluateJavaScript("document.querySelector('.images img').alt") as? String == L10n.chatImageUnavailable)
            #expect(try await harness.webView
                .evaluateJavaScript("document.querySelector('.tools [role=img]:not([aria-hidden=true])')?.getAttribute('aria-label')") as? String ==
                failure)
            #expect(try await harness.webView
                .evaluateJavaScript(
                    "document.querySelector('.thread-open [role=img]:not([aria-hidden=true])')?.getAttribute('aria-label')"
                ) as? String ==
                status)
        }

        @Test
        func pagingKeepsTheBuiltSentAndMountedProjectionBoundedWhileStreaming() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let messages = (0 ..< 400).map { ChatMessage(id: "m-\($0)", role: .assistant, text: "Answer \($0)") }
            var window = ChatConversationWindow()
            window.update(in: messages)
            func projected(_ source: [ChatMessage]) -> [ChatWebRow] {
                ChatWebRowBuilder().rows(for: ChatConversationItem.build(from: Array(source[window.range])))
            }
            for _ in 0 ..< 4 {
                window.earlier(in: messages)
            }
            let olderRange = window.range
            #expect(olderRange == 200 ..< 240)
            var streaming = messages
            streaming.append(ChatMessage(id: "stream", role: .assistant, text: "New", isStreaming: true))
            #expect(window.range == olderRange)
            harness.show(projected(streaming))
            #expect(await harness.waitFor("document.querySelectorAll('#rows > .row').length === 40"))
            #expect(projected(streaming).count == 40)
            window.latest(in: streaming)
            window.update(in: streaming)
            harness.show(projected(streaming))
            #expect(await harness.waitFor("document.body.innerText.includes('New')"))
            for index in 1 ... 3 {
                streaming[streaming.count - 1].text += " token\(index)"
                harness.show(projected(streaming))
                #expect(await harness.waitFor("document.body.innerText.includes('token\(index)')"))
                #expect(try await harness.webView.evaluateJavaScript("window.chatLastUpdate.order.length") as? Int == 40)
                #expect(try await harness.webView.evaluateJavaScript("window.chatLastUpdate.rows.length") as? Int == 1)
                #expect(try await harness.webView.evaluateJavaScript("document.querySelectorAll('#rows > .row').length") as? Int == 40)
            }
            while window.range.lowerBound > 0 {
                window.earlier(in: streaming)
            }
            let oldest = window.range
            window.later(in: streaming)
            #expect(window.range.lowerBound == oldest.upperBound)
            #expect(messages.count == 400)
        }

        @Test
        func promptAndReplyStayMountedAcrossTheFortyMessageBoundary() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var source = (0 ..< 39).map { ChatMessage(id: "old-\($0)", role: .assistant, text: "Old \($0)") }
            source.append(ChatMessage(id: "prompt", role: .user, text: "Keep this prompt visible"))
            var window = ChatConversationWindow()
            window.update(in: source)
            func rows() -> [ChatWebRow] { ChatWebRowBuilder().rows(for: ChatConversationItem.build(from: Array(source[window.range]))) }
            harness.show(rows())
            #expect(await harness.waitFor("document.body.innerText.includes('Keep this prompt visible')"))
            source.append(ChatMessage(id: "reply", role: .assistant, text: "", isStreaming: true))
            window.update(in: source)
            #expect(window.range == 1 ..< 41)
            harness.show(rows())
            #expect(await harness
                .waitFor("document.querySelectorAll('#rows > .row').length === 40 && document.querySelector('[data-row-id=message-reply]') !== null"))
            #expect(try await harness.webView.evaluateJavaScript("document.body.innerText.includes('Keep this prompt visible')") as? Bool == true)
            source[source.count - 1].text = "Streaming reply"
            harness.show(rows())
            #expect(await harness
                .waitFor("document.body.innerText.includes('Streaming reply') && document.body.innerText.includes('Keep this prompt visible')"))
            #expect(try await harness.webView.evaluateJavaScript("window.chatLastUpdate.order.length") as? Int == 40)
            #expect(try await harness.webView.evaluateJavaScript("window.chatLastUpdate.rows.length") as? Int == 1)
        }

        @Test
        func disclosuresKeepKeyboardFocusIncludingNestedWorkSteps() async throws {
            let harness = Harness()
            defer { harness.stop() }
            let notice = ChatWebRow.notice(.init(id: "n", text: "Notice", level: "info"))
            let step = ChatWebRow.assistant(.init(id: "step", markdown: "Answer", reasoning: "Thought", reasoningTitle: "Reasoning", tools: []))
            harness.show([notice, .work(.init(id: "w", title: "Work", steps: [step]))])
            #expect(await harness.waitFor("document.querySelectorAll('[data-toggle]').length === 2"))
            #expect(try await harness.webView.evaluateJavaScript("""
            (() => {
                const activate = button => { button.focus(); button.click(); };
                activate(document.querySelector('.notice button'));
                if (document.activeElement?.getAttribute('aria-expanded') !== 'true') return false;
                document.activeElement.click();
                if (document.activeElement?.getAttribute('aria-expanded') !== 'false') return false;
                activate(document.querySelector('.work > button'));
                if (document.activeElement?.getAttribute('aria-expanded') !== 'true') return false;
                activate(document.querySelector('.work .reasoning button'));
                if (document.activeElement?.getAttribute('aria-expanded') !== 'true') return false;
                document.activeElement.click();
                return document.activeElement?.getAttribute('aria-expanded') === 'false' && document.activeElement.closest('.reasoning') !== null;
            })()
            """) as? Bool == true)
        }

        @Test(arguments: ["en", "ja"])
        func pageLanguageUsesTheAppOverrideIndependentlyOfTheSystemLocale(language: String) async {
            let harness = Harness()
            defer { harness.stop() }
            #expect(L10n.languageCode(for: language) == language)
            harness.show([Self.assistant("Answer")], language: L10n.languageCode(for: language))
            #expect(await harness.waitFor("document.documentElement.lang === '\(language)'"))
            // Language-only updates reach the page even when every row is unchanged.
            let other = language == "en" ? "ja" : "en"
            harness.show([Self.assistant("Answer")], language: L10n.languageCode(for: other))
            #expect(await harness.waitFor("document.documentElement.lang === '\(other)'"))
        }

        private static func assistant(_ markdown: String) -> ChatWebRow {
            .assistant(.init(id: "a", markdown: markdown, reasoningTitle: "", tools: []))
        }

        @MainActor private final class Harness {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            let webView: WKWebView
            let coordinator: ChatWebSurface.Coordinator

            init(reordersToolKeys: Bool = false, rendersAllRows: Bool = false) {
                coordinator = ChatWebSurface(resourceLocator: .testApplication, contentID: "chat", rows: []).makeCoordinator()
                // Frame-controlled tests must not trigger the visible-page watchdog.
                coordinator.isDisplayed = { false }
                window.isReleasedWhenClosed = false
                let configuration = WKWebViewConfiguration()
                configuration.userContentController.add(coordinator, name: "chat")
                configuration.setURLSchemeHandler(coordinator.resources, forURLScheme: ChatWebSurface.scheme)
                // Offscreen WebKit can report visible without drawing frames; drive presentation acknowledgements.
                configuration.userContentController.addUserScript(WKUserScript(source: """
                window.requestAnimationFrame = callback => { setTimeout(callback, 0); return 0; };
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
                if rendersAllRows {
                    // Offscreen geometry checks need rendered rows, as in TranscriptWebSurfaceTests.
                    configuration.userContentController.addUserScript(WKUserScript(source: """
                    const style = document.createElement('style');
                    style.textContent = '.row { content-visibility: visible; }';
                    document.head.append(style);
                    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                }
                configuration.userContentController.addUserScript(WKUserScript(source: """
                const originalApply = window.dahliaChat.apply;
                window.dahliaChat.apply = update => { window.chatLastUpdate = update; originalApply(update); };
                """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                if reordersToolKeys {
                    // Bridge dictionaries need not keep the same key order between updates.
                    configuration.userContentController.addUserScript(WKUserScript(source: """
                    const apply = window.dahliaChat.apply;
                    let reverse = false;
                    window.dahliaChat.apply = update => {
                        for (const row of update.rows) {
                            if (row.kind !== 'assistant') continue;
                            row.tools = row.tools.map(tool => Object.fromEntries(
                                Object.entries(tool).sort(([a], [b]) => reverse ? b.localeCompare(a) : a.localeCompare(b))
                            ));
                        }
                        reverse = !reverse;
                        apply(update);
                    };
                    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                }
                webView = WKWebView(frame: window.contentLayoutRect, configuration: configuration)
                window.contentView = webView
                coordinator.host.view = webView
                coordinator.load()
            }

            func enableResponseTimeout() {
                coordinator.responseTimeout = .milliseconds(300)
                coordinator.isDisplayed = { true }
            }

            func stop() {
                coordinator.stop()
                webView.configuration.userContentController.removeScriptMessageHandler(forName: "chat")
                webView.stopLoading()
                window.contentView = nil
                window.close()
            }

            func show(
                _ rows: [ChatWebRow],
                contentID: String = "chat",
                scrollToTopOnReset: Bool = false,
                images: [UUID: ChatImageAttachment] = [:],
                language: String = L10n.languageCode,
                onAction: @escaping @MainActor (ChatWebSurface.Action) -> Void = { _ in }
            ) {
                coordinator.parent = ChatWebSurface(
                    resourceLocator: .testApplication,
                    contentID: contentID,
                    rows: rows,
                    images: images,
                    language: language,
                    scrollToTopOnReset: scrollToTopOnReset,
                    onAction: onAction
                )
                coordinator.resources.images = images
                coordinator.contentDidChange()
            }

            func waitFor(_ condition: String) async -> Bool {
                await pollUntil(timeout: .seconds(10)) {
                    await (try? self.webView.evaluateJavaScript(condition)) as? Bool == true
                }
            }
        }
    }
#endif
