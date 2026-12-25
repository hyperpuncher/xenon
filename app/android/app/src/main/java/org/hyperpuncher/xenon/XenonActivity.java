package org.hyperpuncher.xenon;

import android.content.Context;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.fonts.Font;
import android.graphics.fonts.FontFamily;
import android.graphics.fonts.FontStyle;
import java.io.IOException;
import android.os.Bundle;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.RelativeLayout;
import androidx.annotation.OptIn;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.ui.AspectRatioFrameLayout;
import androidx.media3.ui.CaptionStyleCompat;
import androidx.media3.ui.SubtitleView;
import org.libsdl.app.SDLActivity;
import org.libsdl.app.SDLSurface;

public class XenonActivity extends SDLActivity {
	private ExoPlayerBridge playerBridge;

	@Override
	protected String[] getLibraries() {
		return new String[] {
			"SDL3",
			"SDL3_ttf",
			"SDL3_image",
			"nfs",
			"main",
		};
	}

	@Override
	protected SDLSurface createSDLSurface(Context context) {
		SDLSurface surface = super.createSDLSurface(context);
		surface.setZOrderMediaOverlay(true);
		surface.getHolder().setFormat(PixelFormat.TRANSLUCENT);
		return surface;
	}

	@OptIn(markerClass = UnstableApi.class)
	@Override
	protected void onCreate(Bundle savedInstanceState) {
		super.onCreate(savedInstanceState);
		if (mLayout == null) {
			return;
		}
		mLayout.setBackgroundColor(Color.BLACK);

		AspectRatioFrameLayout aspectFrame = new AspectRatioFrameLayout(this);
		aspectFrame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
		aspectFrame.setFocusable(false);
		aspectFrame.setVisibility(View.GONE);

		SurfaceView videoSurface = new SurfaceView(this);
		videoSurface.setFocusable(false);
		aspectFrame.addView(
			videoSurface,
			new FrameLayout.LayoutParams(
				ViewGroup.LayoutParams.MATCH_PARENT,
				ViewGroup.LayoutParams.MATCH_PARENT,
				Gravity.CENTER
			)
		);

		RelativeLayout.LayoutParams videoParams = new RelativeLayout.LayoutParams(
			RelativeLayout.LayoutParams.MATCH_PARENT,
			RelativeLayout.LayoutParams.MATCH_PARENT
		);
		videoParams.addRule(RelativeLayout.CENTER_IN_PARENT);
		mLayout.addView(aspectFrame, 0, videoParams);

		SubtitleView subtitleView = new SubtitleView(this);
		subtitleView.setFocusable(false);
		subtitleView.setVisibility(View.GONE);
		subtitleView.setApplyEmbeddedStyles(true);
		subtitleView.setApplyEmbeddedFontSizes(false);
		subtitleView.setFractionalTextSize(45f / 720f);
		subtitleView.setBottomPaddingFraction(0.025f);
		Typeface subTypeface = Typeface.SANS_SERIF;
		try {
			FontFamily family = new FontFamily.Builder(
				new Font.Builder(getAssets(), "Rubik-Medium.ttf")
					.setWeight(FontStyle.FONT_WEIGHT_MEDIUM)
					.setSlant(FontStyle.FONT_SLANT_UPRIGHT)
					.build()
			)
				.addFont(
					new Font.Builder(getAssets(), "Rubik-MediumItalic.ttf")
						.setWeight(FontStyle.FONT_WEIGHT_MEDIUM)
						.setSlant(FontStyle.FONT_SLANT_ITALIC)
						.build()
				)
				.build();
			subTypeface = new Typeface.CustomFallbackBuilder(family)
				.setStyle(new FontStyle(FontStyle.FONT_WEIGHT_MEDIUM, FontStyle.FONT_SLANT_UPRIGHT))
				.build();
		} catch (IOException | RuntimeException ignored) {
		}
		subtitleView.setStyle(
			new CaptionStyleCompat(
				0xFFFFCC00,
				Color.TRANSPARENT,
				Color.TRANSPARENT,
				CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW,
				0x66000000,
				subTypeface
			)
		);
		// Add SubtitleView after mSurface so SDLSurface.draw() (PorterDuff.Mode.CLEAR)
		// does not erase the subtitles drawn onto the Activity window canvas.
		RelativeLayout.LayoutParams subParams = new RelativeLayout.LayoutParams(
			RelativeLayout.LayoutParams.MATCH_PARENT,
			RelativeLayout.LayoutParams.MATCH_PARENT
		);
		mLayout.addView(subtitleView, subParams);

		playerBridge = new ExoPlayerBridge(this, aspectFrame, videoSurface, subtitleView);
	}

	public ExoPlayerBridge getPlayerBridge() {
		return playerBridge;
	}

	@Override
	public boolean dispatchKeyEvent(KeyEvent event) {
		// SDLActivity passes through volume up/down, but not mute.
		if (event.getKeyCode() == KeyEvent.KEYCODE_VOLUME_MUTE) {
			return false;
		}
		return super.dispatchKeyEvent(event);
	}

	@Override
	protected void onPause() {
		if (playerBridge != null) {
			playerBridge.pause();
		}
		super.onPause();
	}

	@Override
	protected void onDestroy() {
		if (playerBridge != null) {
			playerBridge.release();
			playerBridge = null;
		}
		super.onDestroy();
	}
}
