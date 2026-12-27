import 'package:flutter/material.dart';
import '../client/feedback_exception.dart';
import '../models/models.dart';
import '../theme/cupthread_theme.dart';
import '../utils/formatters.dart';
import 'avatar.dart';
import 'markdown_text.dart';

/// Discussion view displaying comments on a feature request with inline composer.
class CommentsView extends StatefulWidget {
  final String featureRequestId;

  const CommentsView({
    super.key,
    required this.featureRequestId,
  });

  @override
  State<CommentsView> createState() => CommentsViewState();
}

class CommentsViewState extends State<CommentsView> {
  List<FeatureRequestComment> _comments = [];
  int? _totalComments;
  bool _isLoading = true;
  Object? _loadError;
  bool _isPosting = false;
  FeatureRequestComment? _replyingTo;

  /// Bumped whenever [CommentsView.featureRequestId] changes, so responses
  /// from an earlier request cannot mutate the new request's state.
  int _requestGeneration = 0;

  /// Bumped on every load, so an older in-flight load cannot overwrite a
  /// newer one for the same request.
  int _loadGeneration = 0;

  /// Comments accepted locally while the current load generation is in flight.
  /// Reconciled into the loaded snapshot when that load finishes so neither
  /// the just-posted comment (issue #131) nor other users' comments fetched by
  /// the reload are dropped.
  final List<FeatureRequestComment> _postedDuringLoad = [];

  /// Page cap for loading the thread, mirroring the client-side walk guard.
  static const int _maxCommentPages = 100;

  final _textController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  @override
  void didUpdateWidget(CommentsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.featureRequestId != widget.featureRequestId) {
      _requestGeneration++;
      _comments = [];
      _totalComments = null;
      _isLoading = true;
      _loadError = null;
      _isPosting = false;
      _textController.clear();
      _replyingTo = null;
      _postedDuringLoad.clear();
      _loadComments();
    }
  }

  /// Reload comments from the server.
  Future<void> reload() => _loadComments();

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    final client = CupThreadTheme.clientOf(context);
    final requestId = widget.featureRequestId;
    final requestGeneration = _requestGeneration;
    final loadGeneration = ++_loadGeneration;
    _postedDuringLoad.clear();
    try {
      // Walk the paginated comments endpoint so long threads load completely,
      // capturing the server-reported thread total for the header count. The
      // cursor guard mirrors [FeedbackClient.fetchComments]: a null, unchanged,
      // or revisited cursor can never advance, so stop instead of looping —
      // but keep every fetched page, including the final one (issue #128),
      // since terminating the walk already guarantees it cannot be appended
      // a second time.
      final all = <FeatureRequestComment>[];
      final seenCursors = <String>{};
      String? cursor;
      var hasMore = true;
      int? total;
      for (var page = 0; hasMore && page < _maxCommentPages; page++) {
        final result =
            await client.fetchCommentsPage(requestId, cursor: cursor);
        total ??= result.total;
        all.addAll(result.comments);
        final next = result.nextCursor;
        final cannotAdvance = result.hasMore &&
            (next == null || next == cursor || seenCursors.contains(next));
        if (next != null) seenCursors.add(next);
        hasMore = result.hasMore && !cannotAdvance;
        cursor = next;
      }
      if (_isCurrentLoad(requestId, requestGeneration, loadGeneration)) {
        final merged = List<FeatureRequestComment>.of(all);
        var appended = 0;
        if (_postedDuringLoad.isNotEmpty) {
          final existingIds = merged
              .map((c) => c.id.trim())
              .where((id) => id.isNotEmpty)
              .toSet();
          for (final posted in _postedDuringLoad) {
            final postedId = posted.id.trim();
            if (postedId.isEmpty || existingIds.add(postedId)) {
              merged.add(posted);
              appended++;
            }
          }
        }
        int? reconciledTotal = total;
        if (reconciledTotal != null) {
          reconciledTotal += appended;
          final visibleCount = merged.where((c) => !c.isHidden).length;
          if (reconciledTotal < visibleCount) {
            reconciledTotal = visibleCount;
          }
        }
        setState(() {
          _comments = merged;
          _totalComments = reconciledTotal;
          _loadError = null;
          _isLoading = false;
          _postedDuringLoad.clear();
        });
      }
    } catch (e) {
      if (_isCurrentLoad(requestId, requestGeneration, loadGeneration)) {
        setState(() {
          if (_postedDuringLoad.isEmpty) {
            _loadError = e;
          }
          _isLoading = false;
        });
      }
    }
  }

  bool _isCurrentLoad(
    String requestId,
    int requestGeneration,
    int loadGeneration,
  ) =>
      _isCurrentRequest(requestId, requestGeneration) &&
      loadGeneration == _loadGeneration;

  bool _isCurrentRequest(String requestId, int generation) =>
      mounted &&
      widget.featureRequestId == requestId &&
      generation == _requestGeneration;

  Future<void> _handlePost() async {
    final body = _textController.text.trim();
    if (body.isEmpty) return;

    final client = CupThreadTheme.clientOf(context);
    final userToken = CupThreadTheme.userTokenOf(context);
    final requestId = widget.featureRequestId;
    final requestGeneration = _requestGeneration;

    setState(() => _isPosting = true);

    try {
      // The draft carries exactly the schema-declared fields: authorship is
      // resolved server-side from the signed-in profile, and the reply
      // target travels as its display name only (`replyToAuthorName` — the
      // schema declares no `replyToClerkId`). A reply target whose id never
      // arrived (e.g. a comment parsed from a legacy flat fixture) must not
      // be sent as `parentId: ''` — the API rejects that with 400
      // invalid_parent — so it degrades to a top-level comment.
      final target = _replyingTo;
      final canReply = target != null && target.id.trim().isNotEmpty;
      final draft = CommentDraft(
        body: body,
        parentId: canReply ? target.id : null,
        replyToAuthorName: canReply ? target.authorName : null,
      );

      final newComment = await client.postComment(
        requestId,
        draft,
        userToken: userToken,
      );

      if (_isCurrentRequest(requestId, requestGeneration)) {
        setState(() {
          // Record the accepted post so any in-flight load from the current
          // generation reconciles it into its snapshot instead of hiding it or
          // discarding other users' new comments (issue #131). Clearing
          // _isLoading and _loadError ensures an overlapping retry or earlier
          // failed reload does not leave the widget stuck on a spinner or
          // stale error state.
          _postedDuringLoad.add(newComment);
          _isLoading = false;
          _loadError = null;
          _comments.add(newComment);
          if (_totalComments != null) _totalComments = _totalComments! + 1;
          _textController.clear();
          _replyingTo = null;
          _isPosting = false;
        });
      }
    } catch (e) {
      if (!mounted || !_isCurrentRequest(requestId, requestGeneration)) return;
      setState(() => _isPosting = false);
      final strings = CupThreadTheme.stringsOf(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is TurnstileRequiredException
              ? strings.verificationRequired
              : e is AuthenticationRequiredException
                  ? strings.signInRequiredToComment
                  : strings.commentPostFailed),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = CupThreadTheme.of(context);
    final strings = CupThreadTheme.stringsOf(context);
    final visibleComments = _comments.where((c) => !c.isHidden).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${strings.comments} (${_totalComments ?? visibleComments.length})',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        if (_isLoading)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: CircularProgressIndicator(color: colors.primary),
            ),
          )
        else if (_loadError != null && visibleComments.isEmpty)
          _buildLoadError(colors, strings)
        else ...[
          if (visibleComments.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                strings.noCommentsYet,
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  color: colors.textMuted,
                  fontSize: 13,
                ),
              ),
            )
          else
            ...visibleComments.map((comment) => _buildCommentItem(comment, colors, strings)),
          const SizedBox(height: 12),
          // The public API accepts comment writes from a Clerk end-user session
          // only; the SDK's anonymous X-User-Token identity is always rejected
          // with 401, so an anonymous session gets a sign-in notice instead of
          // a compose box that can never succeed.
          if (CupThreadTheme.isAnonymous(context))
            _buildSignInNotice(colors, strings)
          else
            _buildComposeBox(colors, strings),
        ],
      ],
    );
  }

  Widget _buildLoadError(CupThreadColors colors, CupThreadStrings strings) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off,
                size: 36, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 8),
            Text(
              strings.failedToLoadRequests,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _loadError = null;
                });
                _loadComments();
              },
              child: Text(strings.retry),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommentItem(
      FeatureRequestComment comment, CupThreadColors colors, CupThreadStrings strings) {
    final isReply = comment.parentId != null;

    return Container(
      margin: EdgeInsets.only(
        left: isReply ? 20 : 0,
        bottom: 10,
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Avatar(
                url: comment.authorAvatarUrl,
                name: comment.authorName,
                size: 26,
              ),
              const SizedBox(width: 8),
              Text(
                comment.authorName ?? strings.anonymous,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                formatRelativeDate(comment.createdAt, strings: strings),
                style: TextStyle(
                  fontSize: 11,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
          if (comment.replyToAuthorName != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                strings.replyingToLabel('@${comment.replyToAuthorName}'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: colors.primary,
                ),
              ),
            ),
          const SizedBox(height: 6),
          MarkdownText(content: comment.body),
          const SizedBox(height: 6),
          // A comment without a usable id cannot be referenced by a reply,
          // so it renders without the reply affordance rather than
          // inviting a reply the API would reject.
          if (comment.id.trim().isNotEmpty)
            GestureDetector(
              onTap: () => setState(() => _replyingTo = comment),
              child: Text(
                strings.reply,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSignInNotice(CupThreadColors colors, CupThreadStrings strings) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline, size: 16, color: colors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              strings.signInRequiredToComment,
              style: TextStyle(
                fontSize: 13,
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposeBox(CupThreadColors colors, CupThreadStrings strings) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_replyingTo != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: colors.chipBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.replyingToLabel(_replyingTo!.authorName ?? strings.anonymous),
                      style: TextStyle(fontSize: 12, color: colors.textSecondary),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _replyingTo = null),
                    child: Text(
                      strings.cancel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: colors.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          TextField(
            controller: _textController,
            maxLines: 2,
            decoration: InputDecoration(
              hintText: strings.writeAComment,
              hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
              filled: true,
              fillColor: colors.inputBg,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: colors.inputBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: colors.inputBorder),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              onPressed: _isPosting ? null : _handlePost,
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.primaryText,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              child: _isPosting
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primaryText,
                      ),
                    )
                  : Text(strings.send, style: const TextStyle(fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }
}
