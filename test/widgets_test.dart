import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cupthread_feedback/cupthread_feedback.dart';

void main() {
  group('FeatureRequestComposeSheet', () {
    testWidgets('renders input fields and submits request', (tester) async {
      bool apiCalled = false;
      Map<String, dynamic>? postedBody;

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests' && request.method == 'POST') {
          apiCalled = true;
          postedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'featureRequestId': 'fr_new_123', 'pending': false}),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.contains('/public/config/')) {
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      FeatureRequestSubmissionResult? submissionResult;

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_token_abc',
            child: Scaffold(
              body: FeatureRequestComposeSheet(
                onSubmitSuccess: (res) {
                  submissionResult = res;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify fields exist
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.text('Title *'), findsOneWidget);
      expect(find.text('Details *'), findsOneWidget);

      // Enter data
      await tester.enterText(find.byType(TextField).at(0), 'Export CSV feature');
      await tester.enterText(find.byType(TextField).at(1), 'Please allow exporting analytics to CSV format');
      await tester.enterText(find.byType(TextField).at(2), 'Alice Developer');

      // Tap submit button
      await tester.tap(find.text('Submit Request'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(apiCalled, isTrue);
      expect(postedBody?['title'], 'Export CSV feature');
      expect(postedBody?['description'], 'Please allow exporting analytics to CSV format');
      expect(postedBody?['requesterName'], 'Alice Developer');
      expect(postedBody?['appKey'], 'app_test_123');
      expect(postedBody?['requesterToken'], 'user_token_abc');
      expect(submissionResult?.featureRequestId, 'fr_new_123');
    });

    testWidgets('FeatureRequestsScreen launches FeatureRequestComposeSheet on add button tap', (tester) async {
      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests') {
          return http.Response(
            jsonEncode({'requests': [], 'totalCount': 0, 'hasMore': false}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.contains('/versions')) {
          return http.Response('[]', 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            child: const FeatureRequestsScreen(),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify "+" button is present in AppBar
      final addButton = find.byIcon(Icons.add).first;
      expect(addButton, findsOneWidget);

      // Tap "+" button to open proposal sheet
      await tester.tap(addButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Ensure FeatureRequestComposeSheet opened (with "Submit Request" button)
      expect(find.byType(FeatureRequestComposeSheet), findsOneWidget);
      expect(find.text('Submit Request'), findsOneWidget);
    });
  });

  group('FeedbackComposer with attachments', () {
    testWidgets('renders attachment list and triggers onPickAttachment callback', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      bool pickCalled = false;
      const testAttachment = FeedbackAttachment(
        kind: AttachmentKind.image,
        key: 'img_test_key_1',
        url: 'https://example.com/screenshot.png',
        filename: 'my_screenshot.png',
        mimeType: 'image/png',
        size: 204800,
      );

      final mockHttpClient = MockClient((request) async {
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            child: Scaffold(
              body: FeedbackComposer(
                onPickAttachment: () async {
                  pickCalled = true;
                  return testAttachment;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Attachments'), findsOneWidget);
      expect(find.text('Add Attachment'), findsOneWidget);

      // Tap Add Attachment
      await tester.tap(find.text('Add Attachment'));
      await tester.pumpAndSettle();

      expect(pickCalled, isTrue);
      expect(find.text('my_screenshot.png'), findsOneWidget);
      expect(find.textContaining('200.0 KB'), findsOneWidget);

      // Verify delete button removes attachment
      expect(find.byTooltip('Remove'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove'));
      await tester.pumpAndSettle();

      expect(find.text('my_screenshot.png'), findsNothing);
    });

    testWidgets('refuses a 9th attachment with the localized cap message', (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const testAttachment = FeedbackAttachment(
        kind: AttachmentKind.image,
        uploadId: 'upl_cap_test',
        filename: 'shot.png',
        mimeType: 'image/png',
      );

      final mockHttpClient = MockClient((request) async {
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            child: Scaffold(
              body: FeedbackComposer(
                onPickAttachment: () async => testAttachment,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Fill the composer up to the 8-attachment cap.
      for (var i = 0; i < 8; i++) {
        await tester.tap(find.text('Add Attachment'));
        await tester.pumpAndSettle();
      }
      expect(find.text('shot.png'), findsNWidgets(8));
      expect(find.textContaining('Too many attachments'), findsNothing);

      // The 9th pick is refused client-side with a localized message.
      await tester.tap(find.text('Add Attachment'));
      await tester.pumpAndSettle();
      expect(find.text('shot.png'), findsNWidgets(8));
      expect(find.textContaining('Too many attachments'), findsOneWidget);
    });
  });

  group('Changelog seen persistence', () {
    testWidgets('marks changelog seen when overlay is closed', (tester) async {
      final storage = MemoryTokenStorage();
      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        storage: storage,
      );

      const entry = ChangelogEntry(
        id: 'cl_1',
        title: 'Release 2.0.0',
        body: 'Big updates in this release',
        publishedAt: '2026-09-01T12:00:00Z',
        versionLabel: '2.0.0',
      );

      expect(await client.hasSeenChangelog('2.0.0'), isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            child: const Scaffold(
              body: ChangelogOverlay(
                entries: [entry],
                config: ChangelogOverlayConfig(),
                autoMarkSeen: true,
              ),
            ),
          ),
        ),
      );
      // One extra frame for CupThreadTheme to restore the anonymous
      // identity from storage before building its child.
      await tester.pump();

      expect(find.text('Release 2.0.0'), findsOneWidget);
      expect(find.byType(ElevatedButton), findsOneWidget);

      // Tap primary action button
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      expect(await client.hasSeenChangelog('2.0.0'), isTrue);
    });
  });

  group('Voting in UI widgets (castVote vs removeVote)', () {
    Map<String, dynamic> createRequestJson({
      String id = 'fr_1',
      int voteCount = 5,
      bool hasVoted = false,
      String? columnId,
    }) {
      return {
        'id': id,
        'appId': 'app_123',
        'title': 'Dark mode support',
        'description': 'Add full dark mode theme',
        'status': 'under_review',
        'approved': true,
        'voteCount': voteCount,
        'hasVoted': hasVoted,
        'isOwnRequest': false,
        if (columnId != null) 'columnId': columnId,
        'createdAt': '2026-09-01T12:00:00Z',
        'updatedAt': '2026-09-01T12:00:00Z',
      };
    }

    testWidgets('FeatureRequestsScreen sends POST to cast vote and DELETE to remove vote', (tester) async {
      final voteMethods = <String>[];

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests') {
          return http.Response(
            jsonEncode({
              'requests': [createRequestJson(voteCount: 5, hasVoted: false)],
              'totalCount': 1,
              'hasMore': false,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/feature-requests/fr_1/vote') {
          voteMethods.add(request.method);
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({'voted': true, 'voteCount': 6}),
              200,
              headers: {'content-type': 'application/json'},
            );
          } else if (request.method == 'DELETE') {
            return http.Response(
              jsonEncode({'voted': false, 'voteCount': 5}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }
        if (request.url.path.contains('/versions')) {
          return http.Response(jsonEncode({'versions': []}), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const FeatureRequestsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('5'), findsOneWidget);

      // First tap: casts vote via POST
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['POST']);
      expect(find.text('6'), findsOneWidget);

      // Second tap: removes vote via DELETE
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['POST', 'DELETE']);
      expect(find.text('5'), findsOneWidget);
    });

    testWidgets('RoadmapBoardScreen sends POST to cast vote and DELETE to remove vote', (tester) async {
      final voteMethods = <String>[];

      final mockHttpClient = MockClient((request) async {
        if (request.url.path.contains('/columns/')) {
          return http.Response(
            jsonEncode({
              'columns': [
                {'id': 'col_1', 'name': 'Planned', 'position': 0}
              ]
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/feature-requests') {
          return http.Response(
            jsonEncode({
              'requests': [createRequestJson(voteCount: 10, hasVoted: true, columnId: 'col_1')],
              'totalCount': 1,
              'hasMore': false,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/feature-requests/fr_1/vote') {
          voteMethods.add(request.method);
          if (request.method == 'DELETE') {
            return http.Response(
              jsonEncode({'voted': false, 'voteCount': 9}),
              200,
              headers: {'content-type': 'application/json'},
            );
          } else if (request.method == 'POST') {
            return http.Response(
              jsonEncode({'voted': true, 'voteCount': 10}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const RoadmapBoardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts voted (10) -> first tap removes vote via DELETE
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['DELETE']);
      expect(find.text('9'), findsOneWidget);

      // Second tap casts vote via POST
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['DELETE', 'POST']);
      expect(find.text('10'), findsOneWidget);
    });

    testWidgets('FeatureRequestDetailSheet sends POST to cast vote and DELETE to remove vote', (tester) async {
      final voteMethods = <String>[];

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_1/vote') {
          voteMethods.add(request.method);
          if (request.method == 'POST') {
            return http.Response(
              jsonEncode({'voted': true, 'voteCount': 8}),
              200,
              headers: {'content-type': 'application/json'},
            );
          } else if (request.method == 'DELETE') {
            return http.Response(
              jsonEncode({'voted': false, 'voteCount': 7}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }
        if (request.url.path.contains('/comments')) {
          return http.Response(jsonEncode({'comments': []}), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      final item = FeatureRequestItem.fromJson(createRequestJson(voteCount: 7, hasVoted: false));

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: FeatureRequestDetailSheet(item: item),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap vote button -> POST
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['POST']);
      expect(find.text('8'), findsOneWidget);

      // Tap vote button again -> DELETE
      await tester.tap(find.byType(VoteButton));
      await tester.pumpAndSettle();

      expect(voteMethods, ['POST', 'DELETE']);
      expect(find.text('7'), findsOneWidget);
    });
  });

  group('CommentsView', () {
    Map<String, dynamic> commentJson(String id) => {
          'id': id,
          'featureRequestId': 'fr_trunc',
          'authorName': 'User $id',
          'body': 'Body of $id',
          'createdAt': '2026-05-01T00:00:00.000Z',
        };

    testWidgets('header shows the server-reported total for a truncated single-page response',
        (tester) async {
      final capturedUrls = <Uri>[];

      final mockHttpClient = MockClient((request) async {
        capturedUrls.add(request.url);
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          return http.Response(
            jsonEncode({
              'comments': [commentJson('cm_1'), commentJson('cm_2')],
              'total': 340,
              'hasMore': false,
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The page payload holds 2 comments, but the header must reflect the
      // server's thread total instead of the rendered list length.
      expect(find.text('Comments (340)'), findsOneWidget);
      final commentsRequests =
          capturedUrls.where((u) => u.path.endsWith('/comments')).toList();
      expect(commentsRequests, hasLength(1));
      expect(commentsRequests.single.queryParameters.containsKey('cursor'), isFalse);
    });

    testWidgets('header falls back to the rendered count when the server omits total',
        (tester) async {
      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          return http.Response(
            jsonEncode({
              'comments': [commentJson('cm_1')],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Comments (1)'), findsOneWidget);
    });

    testWidgets('keeps the final page when the server never advances its cursor',
        (tester) async {
      var requestCount = 0;

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          requestCount++;
          return http.Response(
            jsonEncode({
              'comments': [commentJson('cm_$requestCount')],
              'total': 99,
              'hasMore': true,
              'nextCursor': 'same-cursor',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The walk stops after the second request, but the page fetched at
      // the stuck cursor is fresh content and must still be rendered
      // (issue #128) instead of silently dropped.
      expect(requestCount, 2);
      expect(find.text('Comments (99)'), findsOneWidget);
      expect(find.text('Body of cm_1'), findsOneWidget);
      expect(find.text('Body of cm_2'), findsOneWidget);
    });

    testWidgets('a load landing after an accepted post cannot hide the posted comment',
        (tester) async {
      final reloadPage = Completer<http.Response>();
      final postResponse = Completer<http.Response>();
      var commentsRequests = 0;

      http.Response commentsPage(List<String> ids, int total) => http.Response(
            jsonEncode({
              'comments': ids.map(commentJson).toList(),
              'total': total,
              'hasMore': false,
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          if (request.method == 'GET') {
            commentsRequests++;
            if (commentsRequests == 1) {
              return commentsPage(['cm_1'], 1);
            }
            // The reload's snapshot is served only once released below;
            // it was fetched before the post reached the server, so it
            // still shows the thread without the posted comment.
            return reloadPage.future;
          }
          if (request.method == 'POST') {
            return postResponse.future;
          }
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Comments (1)'), findsOneWidget);

      // Start a reload while the composer is open; its page hangs until it
      // is released below.
      final state = tester.state<CommentsViewState>(find.byType(CommentsView));
      final reloading = state.reload();

      // Post while the reload is still in flight.
      await tester.enterText(find.byType(TextField), 'From the test');
      await tester.tap(find.text('Send'));
      await tester.pump();

      // The server accepts the post first; the widget appends it locally.
      postResponse.complete(
        http.Response(
          jsonEncode({'comment': commentJson('cm_posted')}),
          201,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body of cm_posted'), findsOneWidget);
      expect(find.text('Comments (2)'), findsOneWidget);

      // Only then does the pre-post snapshot land, including another user's
      // new comment (cm_other) fetched before this post reached the server.
      // Reconciling must keep the foreign comment AND the posted comment,
      // and reconcile the header total without regressing (issue #131).
      reloadPage.complete(commentsPage(['cm_1', 'cm_other'], 2));
      await tester.pumpAndSettle();

      expect(find.text('Body of cm_1'), findsOneWidget);
      expect(find.text('Body of cm_other'), findsOneWidget);
      expect(find.text('Body of cm_posted'), findsOneWidget);
      expect(find.text('Comments (3)'), findsOneWidget);

      await reloading;
    });

    testWidgets('a load landing before a post still keeps the fresh list and the appended comment',
        (tester) async {
      final reloadPage = Completer<http.Response>();
      final postResponse = Completer<http.Response>();
      var commentsRequests = 0;

      http.Response commentsPage(List<String> ids, int total) => http.Response(
            jsonEncode({
              'comments': ids.map(commentJson).toList(),
              'total': total,
              'hasMore': false,
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          if (request.method == 'GET') {
            commentsRequests++;
            if (commentsRequests == 1) {
              return commentsPage(['cm_1'], 1);
            }
            return reloadPage.future;
          }
          if (request.method == 'POST') {
            return postResponse.future;
          }
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<CommentsViewState>(find.byType(CommentsView));
      final reloading = state.reload();

      await tester.enterText(find.byType(TextField), 'From the test');
      await tester.tap(find.text('Send'));
      await tester.pump();

      // This time the reload lands while the post is still in flight. The
      // post has not been accepted yet, so the snapshot is not stale: it
      // must still apply. Pump without advancing virtual time — the posting
      // spinner animates continuously, so pumpAndSettle would drive the
      // FakeAsync clock past the client's request timeout and fail the
      // pending POST.
      reloadPage.complete(commentsPage(['cm_1', 'cm_server2'], 2));
      await tester.pump();
      await tester.pump();

      expect(find.text('Body of cm_server2'), findsOneWidget);
      expect(find.text('Comments (2)'), findsOneWidget);

      // The accepted post then appends on top of the fresh list.
      postResponse.complete(
        http.Response(
          jsonEncode({'comment': commentJson('cm_posted')}),
          201,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Body of cm_1'), findsOneWidget);
      expect(find.text('Body of cm_server2'), findsOneWidget);
      expect(find.text('Body of cm_posted'), findsOneWidget);
      expect(find.text('Comments (3)'), findsOneWidget);

      await reloading;
    });

    testWidgets('an accepted post that invalidates an in-flight retry clears the loading spinner',
        (tester) async {
      final retryPage = Completer<http.Response>();
      final postResponse = Completer<http.Response>();
      var commentsRequests = 0;

      http.Response commentsPage(List<String> ids, int total) => http.Response(
            jsonEncode({
              'comments': ids.map(commentJson).toList(),
              'total': total,
              'hasMore': false,
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );

      final mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/v1/feature-requests/fr_trunc/comments') {
          if (request.method == 'GET') {
            commentsRequests++;
            if (commentsRequests == 1) {
              return commentsPage([], 0);
            }
            if (commentsRequests == 2) {
              return http.Response('{"error":"server error"}', 500);
            }
            return retryPage.future;
          }
          if (request.method == 'POST') {
            return postResponse.future;
          }
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final client = FeedbackClient(
        FeedbackClientConfig(
          baseUrl: 'https://api.cupthread.com',
          appKey: 'app_test_123',
        ),
        httpClient: mockHttpClient,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: CupThreadTheme(
            client: client,
            userToken: 'user_tok_1',
            child: const Scaffold(
              body: SingleChildScrollView(
                child: CommentsView(featureRequestId: 'fr_trunc'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Comments (0)'), findsOneWidget);

      // Start posting a comment on an empty thread.
      await tester.enterText(find.byType(TextField), 'From the test');
      await tester.tap(find.text('Send'));
      await tester.pump();

      // While the post is still in flight, a reload fails and shows the Retry
      // button because there are no visible comments yet.
      final state = tester.state<CommentsViewState>(find.byType(CommentsView));
      final failedReload = state.reload();
      await tester.pump();
      await tester.pump();
      await failedReload;

      expect(find.text('Retry'), findsOneWidget);

      // Tapping Retry sets _isLoading = true and starts a third GET that hangs.
      await tester.tap(find.text('Retry'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // The post now succeeds and invalidates the in-flight retry. Clearing
      // _isLoading and _loadError prevents the spinner from staying stuck.
      postResponse.complete(
        http.Response(
          jsonEncode({'comment': commentJson('cm_posted')}),
          201,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Body of cm_posted'), findsOneWidget);
      expect(find.text('Comments (1)'), findsOneWidget);
      expect(find.text('Send'), findsOneWidget);

      // Releasing the invalidated retry must neither overwrite the posted
      // comment nor restore a loading/error state.
      retryPage.complete(commentsPage([], 0));
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Body of cm_posted'), findsOneWidget);
      expect(find.text('Comments (1)'), findsOneWidget);
      expect(commentsRequests, 3);
    });
  });
}
