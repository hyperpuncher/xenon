package org.hyperpuncher.xenon;

import android.app.Activity;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.StyleSpan;
import android.util.Log;
import android.view.Display;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.TrackGroup;
import androidx.media3.common.TrackSelectionOverride;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.common.text.LanguageFeatureSpan;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.ui.AspectRatioFrameLayout;
import androidx.media3.ui.SubtitleView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

@OptIn(markerClass = UnstableApi.class)
public final class ExoPlayerBridge {
	public static final long FLAG_PAUSED = 1L << 0;
	public static final long FLAG_BUFFERING = 1L << 1;
	public static final long FLAG_ENDED = 1L << 2;
	public static final long FLAG_ERROR = 1L << 3;

	private static native void nativeWakeUI();

	private static final class TrackEntry {
		final TrackGroup group;
		final int trackIndex;

		TrackEntry(TrackGroup group, int trackIndex) {
			this.group = group;
			this.trackIndex = trackIndex;
		}
	}

	private final Activity activity;
	private final AspectRatioFrameLayout aspectFrame;
	private final SurfaceView videoSurface;
	private final SubtitleView subtitleView;
	private final Handler mainHandler = new Handler(Looper.getMainLooper());

	@Nullable private ExoPlayer player;
	private final List<TrackEntry> audioTracks = new ArrayList<>();
	private final List<TrackEntry> subtitleTracks = new ArrayList<>();

	private volatile long snapFlags = FLAG_BUFFERING;
	private volatile long snapPositionMs;
	private volatile long snapDurationMs;
	private volatile int snapTracksVersion;
	private volatile String errorMessage = "";
	private volatile String tracksDescription = "";

	private int originalDisplayModeId = -1;
	private float appliedFrameRate = 0f;
	private String[][] preferredAudioGroups = new String[0][];
	private boolean userSelectedAudio = false;
	private int appliedAutoAudioScore = Integer.MIN_VALUE;
	private String[][] preferredSubGroups = new String[0][];
	private boolean userSelectedSubtitle = false;
	private int appliedAutoSubtitleScore = 0;

	private void snapshotPosition(ExoPlayer p) {
		long pos = p.getCurrentPosition();
		long dur = p.getDuration();
		if (pos >= 0) {
			snapPositionMs = pos;
		}
		if (dur != C.TIME_UNSET && dur > 0) {
			snapDurationMs = dur;
		}
	}

	private final Runnable positionPoller = new Runnable() {
		@Override
		public void run() {
			ExoPlayer p = player;
			if (p == null) {
				return;
			}
			snapshotPosition(p);
			mainHandler.postDelayed(this, 200);
		}
	};

	public ExoPlayerBridge(
		Activity activity,
		AspectRatioFrameLayout aspectFrame,
		SurfaceView videoSurface,
		SubtitleView subtitleView
	) {
		this.activity = activity;
		this.aspectFrame = aspectFrame;
		this.videoSurface = videoSurface;
		this.subtitleView = subtitleView;
	}

	private static List<Cue> styleCues(List<Cue> cues) {
		if (cues.isEmpty()) {
			return cues;
		}
		List<Cue> out = new ArrayList<>(cues.size());
		for (Cue cue : cues) {
			Cue.Builder builder = cue.buildUpon()
				.clearWindowColor()
				.setTextSize(Cue.DIMEN_UNSET, Cue.TYPE_UNSET);
			if (cue.text instanceof Spanned) {
				SpannableString styled = SpannableString.valueOf(cue.text);
				for (Object span : styled.getSpans(0, styled.length(), Object.class)) {
					if (span instanceof LanguageFeatureSpan) {
						continue;
					}
					if (span instanceof StyleSpan) {
						int style = ((StyleSpan) span).getStyle();
						if (style == Typeface.ITALIC) {
							continue;
						}
						int start = styled.getSpanStart(span);
						int end = styled.getSpanEnd(span);
						int flags = styled.getSpanFlags(span);
						styled.removeSpan(span);
						if ((style & Typeface.ITALIC) != 0) {
							styled.setSpan(new StyleSpan(Typeface.ITALIC), start, end, flags);
						}
						continue;
					}
					styled.removeSpan(span);
				}
				builder.setText(styled);
			}
			out.add(builder.build());
		}
		return out;
	}

	public void play(
		String url,
		long startMs,
		String[] subUrls,
		String[] subTitles,
		String[] subLangs,
		String[] prefAudio,
		String[] prefSubs
	) {
		snapPositionMs = Math.max(0L, startMs);
		snapDurationMs = 0L;
		snapFlags = FLAG_BUFFERING;
		snapTracksVersion = 0;
		errorMessage = "";
		tracksDescription = "";

		mainHandler.post(() -> startOnMain(url, startMs, subUrls, subTitles, subLangs, prefAudio, prefSubs));
	}

	private void pauseOnMain() {
		if (player != null) {
			snapshotPosition(player);
			player.pause();
			setFlag(FLAG_PAUSED, true);
			safeWake();
		}
	}

	public void pause() {
		if (Looper.myLooper() == Looper.getMainLooper()) {
			pauseOnMain();
		} else {
			mainHandler.post(this::pauseOnMain);
		}
	}

	public void resume() {
		mainHandler.post(() -> {
			if (player != null) {
				player.play();
				setFlag(FLAG_PAUSED, false);
				safeWake();
			}
		});
	}

	public void togglePause() {
		mainHandler.post(() -> {
			if (player == null) {
				return;
			}
			if (player.getPlayWhenReady()) {
				pauseOnMain();
			} else {
				player.play();
				setFlag(FLAG_PAUSED, false);
				safeWake();
			}
		});
	}

	public void seekTo(long posMs) {
		long target = Math.max(0L, posMs);
		snapPositionMs = target;
		mainHandler.post(() -> {
			if (player != null) {
				player.seekTo(target);
				safeWake();
			}
		});
	}

	public void selectAudio(int index) {
		mainHandler.post(() -> {
			if (player == null || index < 0 || index >= audioTracks.size()) {
				return;
			}
			userSelectedAudio = true;
			TrackEntry entry = audioTracks.get(index);
			TrackSelectionParameters params = player.getTrackSelectionParameters()
				.buildUpon()
				.setOverrideForType(new TrackSelectionOverride(entry.group, Collections.singletonList(entry.trackIndex)))
				.build();
			player.setTrackSelectionParameters(params);
		});
	}

	public void selectSubtitle(int index) {
		mainHandler.post(() -> {
			if (player == null) {
				return;
			}
			userSelectedSubtitle = true;
			TrackSelectionParameters.Builder builder = player.getTrackSelectionParameters()
				.buildUpon()
				.clearOverridesOfType(C.TRACK_TYPE_TEXT);
			if (index < 0 || index >= subtitleTracks.size()) {
				builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);
			} else {
				TrackEntry entry = subtitleTracks.get(index);
				builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false);
				builder.setOverrideForType(
					new TrackSelectionOverride(entry.group, Collections.singletonList(entry.trackIndex))
				);
			}
			player.setTrackSelectionParameters(builder.build());
		});
	}

	public void stop() {
		mainHandler.post(this::stopOnMain);
	}

	public void release() {
		mainHandler.post(this::stopOnMain);
	}

	public void pollState(long[] out) {
		out[0] = snapFlags;
		out[1] = snapPositionMs;
		out[2] = snapDurationMs;
		out[3] = snapTracksVersion;
	}

	public String getError() { return errorMessage; }
	public String getTracksDescription() { return tracksDescription; }

	private void setFlag(long bit, boolean enabled) {
		if (enabled) {
			snapFlags |= bit;
		} else {
			snapFlags &= ~bit;
		}
	}

	private void startOnMain(
		String url,
		long startMs,
		String[] subUrls,
		String[] subTitles,
		String[] subLangs,
		String[] prefAudio,
		String[] prefSubs
	) {
		stopOnMain();

		aspectFrame.setVisibility(View.VISIBLE);
		subtitleView.setVisibility(View.VISIBLE);
		subtitleView.setCues(Collections.emptyList());
		activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

		DefaultRenderersFactory renderersFactory = new DefaultRenderersFactory(activity)
			.setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
			.setEnableDecoderFallback(true);

		DefaultLoadControl loadControl = new DefaultLoadControl.Builder()
			.setBufferDurationsMs(15000, 60000, 1500, 3000)
			.build();

		NfsDataSource.Factory dataSourceFactory = new NfsDataSource.Factory(activity);
		DefaultMediaSourceFactory mediaSourceFactory = new DefaultMediaSourceFactory(dataSourceFactory);

		AudioAttributes audioAttributes = new AudioAttributes.Builder()
			.setUsage(C.USAGE_MEDIA)
			.setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
			.build();

		ExoPlayer p = new ExoPlayer.Builder(activity, renderersFactory)
			.setMediaSourceFactory(mediaSourceFactory)
			.setLoadControl(loadControl)
			.setAudioAttributes(audioAttributes, /* handleAudioFocus= */ true)
			.setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS)
			.build();

		userSelectedAudio = false;
		appliedAutoAudioScore = Integer.MIN_VALUE;
		userSelectedSubtitle = false;
		appliedAutoSubtitleScore = 0;
		List<String> flatAudio = new ArrayList<>();
		preferredAudioGroups = parseLangGroups(prefAudio, flatAudio);
		List<String> flatSubs = new ArrayList<>();
		preferredSubGroups = parseLangGroups(prefSubs, flatSubs);

		TrackSelectionParameters.Builder trackBuilder = p.getTrackSelectionParameters().buildUpon();
		if (!flatAudio.isEmpty()) {
			trackBuilder.setPreferredAudioLanguages(flatAudio.toArray(new String[0]));
		}
		if (!flatSubs.isEmpty()) {
			trackBuilder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false);
			trackBuilder.setPreferredTextLanguages(flatSubs.toArray(new String[0]));
		} else {
			trackBuilder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);
		}
		p.setTrackSelectionParameters(trackBuilder.build());

		p.setVideoSurfaceView(videoSurface);
		p.addListener(new Player.Listener() {
			@Override
			public void onPlaybackStateChanged(int playbackState) {
				Log.i("xenon", "exoplayer state=" + playbackState + " dur=" + p.getDuration());
				snapshotPosition(p);
				setFlag(FLAG_BUFFERING, playbackState == Player.STATE_BUFFERING);
				if (playbackState == Player.STATE_ENDED) {
					setFlag(FLAG_ENDED, true);
				}
				safeWake();
			}

			@Override
			public void onIsPlayingChanged(boolean isPlaying) {
				snapshotPosition(p);
				mainHandler.removeCallbacks(positionPoller);
				if (isPlaying) {
					mainHandler.postDelayed(positionPoller, 200);
				}
				setFlag(FLAG_PAUSED, !p.getPlayWhenReady());
				safeWake();
			}

			@Override
			public void onRenderedFirstFrame() {
				Log.i("xenon", "exoplayer first frame rendered");
			}

			@Override
			public void onVideoSizeChanged(VideoSize videoSize) {
				Log.i("xenon", "exoplayer videoSize=" + videoSize.width + "x" + videoSize.height);
				if (videoSize.width > 0 && videoSize.height > 0) {
					float ratio = ((float) videoSize.width * videoSize.pixelWidthHeightRatio) / (float) videoSize.height;
					aspectFrame.setAspectRatio(ratio);
				}
				updateFrameRateFromTracks(p.getCurrentTracks());
			}

			@Override
			public void onTracksChanged(Tracks tracks) {
				maybeSelectBestAudio(p, tracks);
				maybeSelectBestSubtitle(p, tracks);
				rebuildTracks(tracks);
				updateFrameRateFromTracks(tracks);
				safeWake();
			}

			@Override
			public void onCues(CueGroup cueGroup) {
				subtitleView.setCues(styleCues(cueGroup.cues));
			}

			@Override
			public void onPlayerError(PlaybackException error) {
				Log.e("xenon", "exoplayer error: " + error.getErrorCodeName(), error);
				String msg = error.getMessage();
				errorMessage = (msg != null && !msg.isEmpty()) ? msg : error.getErrorCodeName();
				setFlag(FLAG_BUFFERING, false);
				setFlag(FLAG_ERROR, true);
				safeWake();
			}
		});

		MediaItem.Builder itemBuilder = new MediaItem.Builder().setUri(Uri.parse(url));
		if (subUrls != null && subUrls.length > 0) {
			List<MediaItem.SubtitleConfiguration> subs = new ArrayList<>(subUrls.length);
			for (int i = 0; i < subUrls.length; i++) {
				String sUrl = subUrls[i];
				if (sUrl == null || sUrl.isEmpty()) {
					continue;
				}
				String sTitle = (subTitles != null && i < subTitles.length) ? subTitles[i] : "";
				String sLang = (subLangs != null && i < subLangs.length) ? subLangs[i] : "";
				MediaItem.SubtitleConfiguration.Builder sb = new MediaItem.SubtitleConfiguration.Builder(Uri.parse(sUrl))
					.setId("ext:" + i)
					.setMimeType(subtitleMimeType(sUrl));
				if (sLang != null && !sLang.isEmpty()) {
					sb.setLanguage(sLang);
				}
				if (sTitle != null && !sTitle.isEmpty()) {
					sb.setLabel(sTitle);
				}
				subs.add(sb.build());
			}
			itemBuilder.setSubtitleConfigurations(subs);
		}

		player = p;
		p.setMediaItem(itemBuilder.build(), Math.max(0L, startMs));
		p.prepare();
		p.setPlayWhenReady(true);
		safeWake();
	}

	private void stopOnMain() {
		mainHandler.removeCallbacks(positionPoller);
		if (player != null) {
			snapshotPosition(player);
			player.clearVideoSurfaceView(videoSurface);
			player.release();
			player = null;
		}
		audioTracks.clear();
		subtitleTracks.clear();
		subtitleView.setCues(Collections.emptyList());
		subtitleView.setVisibility(View.GONE);
		aspectFrame.setVisibility(View.GONE);
		activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
		restoreDisplayMode();
		NfsDataSource.flushCache();
	}

	private void updateFrameRateFromTracks(Tracks tracks) {
		for (Tracks.Group group : tracks.getGroups()) {
			if (group.getType() != C.TRACK_TYPE_VIDEO || !group.isSelected()) {
				continue;
			}
			for (int i = 0; i < group.length; i++) {
				if (!group.isTrackSelected(i)) {
					continue;
				}
				float fps = group.getTrackFormat(i).frameRate;
				if (fps > 10f && fps <= 240f) {
					matchDisplayFrameRate(fps);
					return;
				}
			}
		}
	}

	private void matchDisplayFrameRate(float fps) {
		if (Math.abs(fps - appliedFrameRate) < 0.01f) {
			return;
		}
		Display display = getActivityDisplay();
		if (display == null) {
			return;
		}
		Display.Mode current = display.getMode();
		if (originalDisplayModeId < 0) {
			originalDisplayModeId = current.getModeId();
		}
		Display.Mode best = null;
		float bestScore = Float.MAX_VALUE;
		for (Display.Mode mode : display.getSupportedModes()) {
			if (mode.getPhysicalWidth() != current.getPhysicalWidth()
				|| mode.getPhysicalHeight() != current.getPhysicalHeight()) {
				continue;
			}
			float rate = mode.getRefreshRate();
			float ratio = rate / fps;
			float nearestMultiple = Math.max(1f, Math.round(ratio));
			if (nearestMultiple > 5f) {
				continue;
			}
			float diff = Math.abs(rate - fps * nearestMultiple);
			if (diff <= 0.1f) {
				float score = diff + (nearestMultiple - 1f) * 0.5f;
				if (score < bestScore) {
					bestScore = score;
					best = mode;
				}
			}
		}
		if (best != null && best.getModeId() != current.getModeId()) {
			WindowManager.LayoutParams lp = activity.getWindow().getAttributes();
			lp.preferredDisplayModeId = best.getModeId();
			activity.getWindow().setAttributes(lp);
		}
		appliedFrameRate = fps;
	}

	private void restoreDisplayMode() {
		if (originalDisplayModeId >= 0) {
			WindowManager.LayoutParams lp = activity.getWindow().getAttributes();
			lp.preferredDisplayModeId = originalDisplayModeId;
			activity.getWindow().setAttributes(lp);
			originalDisplayModeId = -1;
		}
		appliedFrameRate = 0f;
	}

	@Nullable
	private Display getActivityDisplay() {
		if (Build.VERSION.SDK_INT >= 30) {
			return activity.getDisplay();
		}
		WindowManager wm = activity.getWindowManager();
		return wm != null ? wm.getDefaultDisplay() : null;
	}

	private void rebuildTracks(Tracks tracks) {
		audioTracks.clear();
		subtitleTracks.clear();
		StringBuilder sb = new StringBuilder();

		for (Tracks.Group group : tracks.getGroups()) {
			int type = group.getType();
			if (type != C.TRACK_TYPE_AUDIO && type != C.TRACK_TYPE_TEXT) {
				continue;
			}
			TrackGroup mediaGroup = group.getMediaTrackGroup();
			for (int i = 0; i < group.length; i++) {
				Format fmt = group.getTrackFormat(i);
				boolean selected = group.isTrackSelected(i);
				boolean supported = group.isTrackSupported(i);
				String lang = sanitizeField(fmt.language);
				String mime = sanitizeField(fmt.sampleMimeType);
				String title = sanitizeField(fmt.label);
				if (type == C.TRACK_TYPE_AUDIO) {
					int id = audioTracks.size();
					audioTracks.add(new TrackEntry(mediaGroup, i));
					sb.append("a\t").append(id).append('\t')
						.append(selected ? '1' : '0').append('\t')
						.append(supported ? '1' : '0').append('\t')
						.append(lang).append('\t')
						.append(mime).append('\t')
						.append(fmt.channelCount).append('\t')
						.append(title).append('\n');
				} else {
					int id = subtitleTracks.size();
					subtitleTracks.add(new TrackEntry(mediaGroup, i));
					boolean external = fmt.id != null && fmt.id.startsWith("ext:");
					boolean forced = (fmt.selectionFlags & C.SELECTION_FLAG_FORCED) != 0;
					boolean sdh = (fmt.roleFlags & C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND) != 0;
					sb.append("s\t").append(id).append('\t')
						.append(selected ? '1' : '0').append('\t')
						.append(supported ? '1' : '0').append('\t')
						.append(lang).append('\t')
						.append(mime).append('\t')
						.append(external ? '1' : '0').append('\t')
						.append(forced ? '1' : '0').append('\t')
						.append(sdh ? '1' : '0').append('\t')
						.append(title).append('\n');
				}
			}
		}

		tracksDescription = sb.toString();
		snapTracksVersion++;
	}

	private static String sanitizeField(@Nullable String value) {
		if (value == null || value.isEmpty()) {
			return "";
		}
		return value.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ').trim();
	}

	private static String[][] parseLangGroups(@Nullable String[] rawGroups, List<String> flatOut) {
		List<String[]> parsed = new ArrayList<>();
		if (rawGroups != null) {
			for (String group : rawGroups) {
				if (group == null || group.isEmpty()) {
					continue;
				}
				String[] aliases = group.split(",");
				parsed.add(aliases);
				Collections.addAll(flatOut, aliases);
			}
		}
		return parsed.toArray(new String[0][]);
	}

	private static int languageRank(String[][] groups, @Nullable String language) {
		if (language == null || language.isEmpty() || "und".equalsIgnoreCase(language)) {
			return 0;
		}
		String base = language;
		int dash = base.indexOf('-');
		if (dash >= 0) {
			base = base.substring(0, dash);
		}
		for (int i = 0; i < groups.length; i++) {
			for (String code : groups[i]) {
				if (base.equalsIgnoreCase(code)) {
					return groups.length - i;
				}
			}
		}
		return 0;
	}

	private static boolean labelContains(@Nullable String label, String needleLower) {
		return label != null && !label.isEmpty() && label.toLowerCase(Locale.ROOT).contains(needleLower);
	}

	private static boolean labelHasToken(@Nullable String label, String wanted) {
		if (label == null || label.isEmpty()) {
			return false;
		}
		int len = label.length();
		int i = 0;
		while (i < len) {
			while (i < len && !Character.isLetterOrDigit(label.charAt(i))) {
				i++;
			}
			int start = i;
			while (i < len && Character.isLetterOrDigit(label.charAt(i))) {
				i++;
			}
			if (i > start && label.substring(start, i).equalsIgnoreCase(wanted)) {
				return true;
			}
		}
		return false;
	}

	private int scoreAudioFormat(Format fmt) {
		String lower = fmt.label != null ? fmt.label.toLowerCase(Locale.ROOT) : "";
		int base;
		if ((fmt.roleFlags & (C.ROLE_FLAG_COMMENTARY | C.ROLE_FLAG_DESCRIBES_VIDEO)) != 0
			|| lower.contains("commentary")
			|| lower.contains("комментар")
			|| lower.contains("audio description")
			|| lower.contains("тифло")) {
			base = -10_000;
		} else if ((fmt.roleFlags & C.ROLE_FLAG_DUB) != 0
			|| lower.contains("dub")
			|| lower.contains("дубляж")
			|| lower.contains("mvo")
			|| lower.contains("dvo")) {
			base = -100;
		} else if (lower.contains("original") || lower.contains("оригинал")) {
			base = 1_000;
		} else {
			base = (fmt.selectionFlags & C.SELECTION_FLAG_DEFAULT) != 0 ? 10 : 0;
		}
		int langRank = languageRank(preferredAudioGroups, fmt.language);
		if (base < 0) {
			return base * 100 + langRank * 10 + 1;
		}
		int marked = base >= 900 ? 1 : 0;
		return marked * 1_000_000 + langRank * 10_000 + base * 2 + 1;
	}

	private void maybeSelectBestAudio(ExoPlayer p, Tracks tracks) {
		if (userSelectedAudio) {
			return;
		}
		TrackGroup bestGroup = null;
		int bestTrackIndex = -1;
		int bestScore = Integer.MIN_VALUE;
		boolean bestSelected = false;
		for (Tracks.Group group : tracks.getGroups()) {
			if (group.getType() != C.TRACK_TYPE_AUDIO) {
				continue;
			}
			for (int i = 0; i < group.length; i++) {
				if (!group.isTrackSupported(i)) {
					continue;
				}
				int score = scoreAudioFormat(group.getTrackFormat(i));
				if (bestGroup == null || score > bestScore) {
					bestScore = score;
					bestGroup = group.getMediaTrackGroup();
					bestTrackIndex = i;
					bestSelected = group.isTrackSelected(i);
				}
			}
		}
		if (bestGroup != null && bestScore > appliedAutoAudioScore) {
			appliedAutoAudioScore = bestScore;
			if (!bestSelected) {
				TrackSelectionParameters params = p.getTrackSelectionParameters()
					.buildUpon()
					.setOverrideForType(
						new TrackSelectionOverride(bestGroup, Collections.singletonList(bestTrackIndex))
					)
					.build();
				p.setTrackSelectionParameters(params);
			}
		}
	}

	private int scoreSubtitleFormat(Format fmt) {
		if ((fmt.roleFlags & C.ROLE_FLAG_COMMENTARY) != 0
			|| labelHasToken(fmt.label, "commentary")
			|| labelContains(fmt.label, "комментар")) {
			return 0;
		}
		int langRank = languageRank(preferredSubGroups, fmt.language);
		if (langRank == 0) {
			return 0;
		}
		int score = langRank * 10_000;
		boolean forced = (fmt.selectionFlags & C.SELECTION_FLAG_FORCED) != 0
			|| labelHasToken(fmt.label, "forced");
		if (forced) {
			score -= 2_000;
		}
		boolean external = fmt.id != null && fmt.id.startsWith("ext:");
		if (external) {
			score += 500;
		}
		String mime = fmt.sampleMimeType != null ? fmt.sampleMimeType : "";
		switch (mime) {
			case MimeTypes.APPLICATION_SUBRIP:
				score += 300;
				break;
			case MimeTypes.TEXT_VTT:
				score += 250;
				break;
			case MimeTypes.TEXT_SSA:
				score += 200;
				break;
			case MimeTypes.APPLICATION_PGS:
			case MimeTypes.APPLICATION_VOBSUB:
			case MimeTypes.APPLICATION_DVBSUBS:
				score -= 1_000;
				break;
			default:
				break;
		}
		if ((fmt.selectionFlags & C.SELECTION_FLAG_DEFAULT) != 0) {
			score += 5;
		}
		boolean sdh = (fmt.roleFlags & C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND) != 0
			|| labelHasToken(fmt.label, "sdh")
			|| labelHasToken(fmt.label, "cc");
		if (sdh) {
			score -= 10;
		}
		return score;
	}

	private void maybeSelectBestSubtitle(ExoPlayer p, Tracks tracks) {
		if (userSelectedSubtitle || preferredSubGroups.length == 0) {
			return;
		}
		TrackGroup bestGroup = null;
		int bestTrackIndex = -1;
		int bestScore = 0;
		boolean bestSelected = false;
		boolean anyTextSelected = false;
		for (Tracks.Group group : tracks.getGroups()) {
			if (group.getType() != C.TRACK_TYPE_TEXT) {
				continue;
			}
			for (int i = 0; i < group.length; i++) {
				if (group.isTrackSelected(i)) {
					anyTextSelected = true;
				}
				if (!group.isTrackSupported(i)) {
					continue;
				}
				int score = scoreSubtitleFormat(group.getTrackFormat(i));
				if (score > bestScore) {
					bestScore = score;
					bestGroup = group.getMediaTrackGroup();
					bestTrackIndex = i;
					bestSelected = group.isTrackSelected(i);
				}
			}
		}
		if (bestGroup != null && bestScore > appliedAutoSubtitleScore) {
			appliedAutoSubtitleScore = bestScore;
			if (!bestSelected) {
				TrackSelectionParameters params = p.getTrackSelectionParameters()
					.buildUpon()
					.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
					.setOverrideForType(
						new TrackSelectionOverride(bestGroup, Collections.singletonList(bestTrackIndex))
					)
					.build();
				p.setTrackSelectionParameters(params);
			}
		} else if (bestGroup == null && appliedAutoSubtitleScore == 0 && anyTextSelected) {
			appliedAutoSubtitleScore = -1;
			TrackSelectionParameters params = p.getTrackSelectionParameters()
				.buildUpon()
				.clearOverridesOfType(C.TRACK_TYPE_TEXT)
				.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
				.build();
			p.setTrackSelectionParameters(params);
		}
	}

	private static String subtitleMimeType(String url) {
		String clean = url;
		int query = clean.indexOf('?');
		if (query >= 0) {
			clean = clean.substring(0, query);
		}
		String lower = clean.toLowerCase(Locale.US);
		if (lower.endsWith(".ass") || lower.endsWith(".ssa")) {
			return MimeTypes.TEXT_SSA;
		}
		if (lower.endsWith(".vtt")) {
			return MimeTypes.TEXT_VTT;
		}
		if (lower.endsWith(".sup")) {
			return MimeTypes.APPLICATION_PGS;
		}
		if (lower.endsWith(".sub")) {
			return MimeTypes.APPLICATION_VOBSUB;
		}
		return MimeTypes.APPLICATION_SUBRIP;
	}

	private static void safeWake() {
		try {
			nativeWakeUI();
		} catch (UnsatisfiedLinkError ignored) {
		}
	}
}
