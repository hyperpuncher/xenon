package org.hyperpuncher.xenon;

import android.content.Context;
import android.net.Uri;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.BaseDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.DefaultDataSource;
import java.io.IOException;

@OptIn(markerClass = UnstableApi.class)
public final class NfsDataSource extends BaseDataSource {
	private static native long nativeOpen(String url, long offset);
	private static native long nativeLength(long handle);
	private static native int nativeRead(long handle, byte[] buffer, int offset, int length);
	private static native void nativeClose(long handle);
	private static native void nativeFlushCache();

	public static void flushCache() {
		try {
			nativeFlushCache();
		} catch (UnsatisfiedLinkError ignored) {
		}
	}

	@Nullable private Uri uri;
	private long handle;
	private long bytesRemaining;
	private boolean opened;

	public NfsDataSource() {
		super(/* isNetwork= */ true);
	}

	@Override
	public long open(DataSpec dataSpec) throws IOException {
		uri = dataSpec.uri;
		transferInitializing(dataSpec);
		long h = nativeOpen(uri.toString(), dataSpec.position);
		if (h == 0) {
			throw new IOException("failed to open NFS stream: " + uri);
		}
		handle = h;
		opened = true;

		long totalLength = nativeLength(handle);
		if (totalLength < 0) {
			bytesRemaining = C.LENGTH_UNSET;
		} else {
			long available = Math.max(0L, totalLength - dataSpec.position);
			if (dataSpec.length != C.LENGTH_UNSET) {
				bytesRemaining = Math.min(available, dataSpec.length);
			} else {
				bytesRemaining = available;
			}
		}

		transferStarted(dataSpec);
		return bytesRemaining;
	}

	@Override
	public int read(byte[] buffer, int offset, int length) throws IOException {
		if (length == 0) {
			return 0;
		}
		if (bytesRemaining == 0) {
			return C.RESULT_END_OF_INPUT;
		}
		int toRead = length;
		if (bytesRemaining != C.LENGTH_UNSET) {
			toRead = (int) Math.min(length, bytesRemaining);
		}
		int read = nativeRead(handle, buffer, offset, toRead);
		if (read < 0) {
			throw new IOException("NFS read failed");
		}
		if (read == 0) {
			return C.RESULT_END_OF_INPUT;
		}
		if (bytesRemaining != C.LENGTH_UNSET) {
			bytesRemaining -= read;
		}
		bytesTransferred(read);
		return read;
	}

	@Nullable
	@Override
	public Uri getUri() {
		return uri;
	}

	@Override
	public void close() {
		uri = null;
		if (handle != 0) {
			nativeClose(handle);
			handle = 0;
		}
		if (opened) {
			opened = false;
			transferEnded();
		}
	}

	public static final class Factory implements DataSource.Factory {
		private final DataSource.Factory fallback;

		public Factory(Context context) {
			this.fallback = new DefaultDataSource.Factory(context.getApplicationContext());
		}

		@Override
		public DataSource createDataSource() {
			return new SchemeRouterDataSource(fallback.createDataSource());
		}
	}

	private static final class SchemeRouterDataSource implements DataSource {
		private final DataSource fallback;
		private final NfsDataSource nfs = new NfsDataSource();
		@Nullable private DataSource active;

		SchemeRouterDataSource(DataSource fallback) {
			this.fallback = fallback;
		}

		@Override
		public void addTransferListener(androidx.media3.datasource.TransferListener transferListener) {
			nfs.addTransferListener(transferListener);
			fallback.addTransferListener(transferListener);
		}

		@Override
		public long open(DataSpec dataSpec) throws IOException {
			String scheme = dataSpec.uri.getScheme();
			active = "nfs".equalsIgnoreCase(scheme) ? nfs : fallback;
			return active.open(dataSpec);
		}

		@Override
		public int read(byte[] buffer, int offset, int length) throws IOException {
			return active == null ? C.RESULT_END_OF_INPUT : active.read(buffer, offset, length);
		}

		@Nullable
		@Override
		public Uri getUri() {
			return active == null ? null : active.getUri();
		}

		@Override
		public void close() throws IOException {
			if (active != null) {
				try {
					active.close();
				} finally {
					active = null;
				}
			}
		}
	}
}
