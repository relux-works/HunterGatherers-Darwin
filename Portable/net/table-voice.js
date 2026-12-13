function stopCapture(track) {
  if (!track) return true;
  const device = track.mediaStreamTrack;
  try {
    track.stop();
  } catch {
    /* The browser still owns the original capture handle. */
  }
  if (device.readyState !== 'ended') {
    try {
      device.stop();
    } catch {
      /* An unresolved capture requires disconnecting voice. */
    }
  }
  return device.readyState === 'ended';
}

export class TableVoice {
  constructor(changed, audioHost) {
    this.changed = changed;
    this.audioHost = audioHost;
    this.room = null;
    this.localTrack = null;
    this.generation = 0;
    this.state = 'left';
    this.error = null;
    this.startingCapture = null;
    this.retiringTrack = null;
    this.deaf = false;
    this.volume = 0.8;
    this.speakers = new Set();
    this.attached = new Map();
    this.roster = [];
    this.levels = {};
    this.mutedPeers = new Set();
    this.holding = false;
    this.holdGeneration = 0;
    this.captureGeneration = 0;
    globalThis.addEventListener?.('pagehide', () => this.leave());
    globalThis.addEventListener?.('blur', () => this.endHold());
    document.addEventListener('visibilitychange', () => {
      if (document.hidden && this.state !== 'left') this.leave();
    });
  }

  get microphone() {
    const track = this.localTrack;
    if (!track || this.state !== 'connected' || track.mediaStreamTrack.readyState !== 'live')
      return false;
    const publication = this.room.localParticipant.getTrackPublication(this.micSource);
    return publication?.track === track && !publication.isMuted;
  }
  get micBusy() {
    return this.startingCapture !== null || this.retiringTrack !== null;
  }
  get micStarting() {
    return this.startingCapture !== null && this.startingCapture === this.captureGeneration;
  }
  get playbackBlocked() {
    return this.room?.canPlaybackAudio === false;
  }
  get people() {
    if (!this.room || this.state === 'joining') return [];
    return [this.room.localParticipant, ...this.room.remoteParticipants.values()].map((p) => ({
      id: p.identity,
      name: p.name || p.identity,
      local: p === this.room.localParticipant,
      mic: p === this.room.localParticipant ? this.microphone : p.isMicrophoneEnabled,
      level: p.audioLevel,
      speaking:
        this.speakers.has(p.identity) && (p !== this.room.localParticipant || this.microphone)
    }));
  }

  setRoster(view) {
    const ids = (view?.players || [])
      .map((p) => p.id)
      .filter((id) => id && id !== view.memberId)
      .sort();
    if (ids.join(',') === this.roster.join(',')) return;
    this.roster = ids;
    this.applyRoster();
  }

  applyRoster() {
    if (this.room && this.state === 'connected') {
      this.room.localParticipant.setTrackSubscriptionPermissions(
        false,
        this.roster.map((participantIdentity) => ({ participantIdentity, allowAll: true }))
      );
    }
  }

  detachPeer(identity, track) {
    const current = this.attached.get(identity);
    if (!current || (track && current.track !== track)) return;
    current.track.detach(current.element);
    current.element.pause();
    current.element.remove();
    this.attached.delete(identity);
  }

  async join(client) {
    if (this.state !== 'left') return;
    if (!client.view?.voiceAvailable || !client.view.connected || !globalThis.RTCPeerConnection) {
      this.error = 'voice.unavailable';
      this.changed();
      return;
    }
    const generation = ++this.generation;
    this.state = 'joining';
    this.error = null;
    this.deaf = false;
    this.changed();
    const controller = new AbortController();
    this.grantRequest = controller;
    const timeout = setTimeout(() => controller.abort(), 15_000);
    try {
      const [{ Room, RoomEvent, Track, setLogLevel, createLocalAudioTrack }, { voice }] =
        await Promise.all([
          import('../vendor/livekit-browser.js'),
          client.tableRequest('voice', 'voice', { body: { version: 1 }, signal: controller.signal })
        ]);
      if (generation !== this.generation) return;
      if (
        voice.version !== 1 ||
        voice.identity !== client.view.memberId ||
        voice.room !== 'tc-' + client.view.tableId
      )
        throw Error('Wrong media room');
      setLogLevel('silent');
      const room = new Room({
        adaptiveStream: false,
        dynacast: false,
        publishDefaults: { stopMicTrackOnMute: true },
        audioCaptureDefaults: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true
        }
      });
      this.room = room;
      this.acquireMic = createLocalAudioTrack;
      this.micSource = Track.Source.Microphone;
      const active = () => generation === this.generation && this.room === room;
      const refresh = () => {
        if (active()) this.changed();
      };
      room.on(RoomEvent.TrackSubscribed, (track, publication, peer) => {
        if (
          !active() ||
          track.kind !== Track.Kind.Audio ||
          publication.source !== Track.Source.Microphone
        )
          return;
        this.detachPeer(peer.identity);
        const el = track.attach();
        el.dataset.voiceMember = peer.identity;
        el.autoplay = true;
        this.attached.set(peer.identity, { track, element: el });
        this.audioHost.append(el);
        this.applyOutput();
        refresh();
      });
      room.on(RoomEvent.TrackUnsubscribed, (track, publication, peer) => {
        if (active()) this.detachPeer(peer.identity, track);
        refresh();
      });
      room.on(RoomEvent.ParticipantDisconnected, (peer) => {
        if (active()) this.detachPeer(peer.identity);
        refresh();
      });
      for (const event of [
        RoomEvent.ParticipantConnected,
        RoomEvent.TrackUnmuted,
        RoomEvent.LocalTrackPublished,
        RoomEvent.AudioPlaybackStatusChanged
      ])
        room.on(event, refresh);
      for (const [event, removed] of [
        [RoomEvent.TrackMuted, false],
        [RoomEvent.LocalTrackUnpublished, true]
      ]) {
        room.on(event, (publication, peer) => {
          if (active()) this.publicationChanged(publication, peer, removed);
          refresh();
        });
      }
      room.on(RoomEvent.ActiveSpeakersChanged, (speakers) => {
        if (active()) {
          this.speakers = new Set(speakers.map((p) => p.identity));
          refresh();
        }
      });
      room.on(RoomEvent.Reconnecting, () => {
        if (active()) {
          this.state = 'reconnecting';
          this.mute();
          refresh();
        }
      });
      room.on(RoomEvent.Reconnected, () => {
        if (active()) {
          this.state = 'connected';
          this.applyRoster();
          this.applyOutput();
          refresh();
        }
      });
      room.on(RoomEvent.Disconnected, () => {
        if (active()) {
          this.leave();
          this.error = 'voice.disconnected';
          this.changed();
        }
      });
      // Joining only subscribes. Microphone permission is requested by the separate user action below.
      await room.connect(voice.url, voice.token, { autoSubscribe: true });
      if (!active()) {
        await room.disconnect();
        return;
      }
      this.state = 'connected';
      this.applyRoster();
      this.applyOutput();
      refresh();
    } catch {
      if (generation === this.generation) {
        this.leave();
        this.error = 'voice.connectError';
        this.changed();
      }
    } finally {
      clearTimeout(timeout);
    }
  }

  publicationChanged(publication, peer, removed) {
    const track = this.localTrack;
    if (
      !track ||
      peer !== this.room?.localParticipant ||
      publication.source !== this.micSource ||
      publication.track !== track
    )
      return;
    const current = peer.getTrackPublication(this.micSource);
    if (removed ? current : current !== publication || !publication.isMuted) return;
    this.holding = false;
    this.holdGeneration++;
    this.error = 'voice.micStopped';
    this.mute(removed);
  }

  async toggleMic(hold = false) {
    const room = this.room;
    if (!room || this.state !== 'connected' || this.micBusy || this.deaf) return;
    if (this.microphone) {
      await this.mute();
      return;
    }
    const holdGeneration = this.holdGeneration,
      captureGeneration = ++this.captureGeneration;
    const canceled = () =>
      room !== this.room ||
      this.state !== 'connected' ||
      this.deaf ||
      document.hidden ||
      captureGeneration !== this.captureGeneration ||
      (hold && (!this.holding || this.holdGeneration !== holdGeneration));
    this.startingCapture = captureGeneration;
    this.error = null;
    this.changed();
    let track;
    try {
      // Permission acquisition can resolve after navigation, PTT release or an interruption.
      // Owning this track directly lets us stop the physical microphone even before publishing.
      track = await this.acquireMic({
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true
      });
      if (canceled()) {
        if (!stopCapture(track) && room === this.room) this.leave();
        return;
      }
      this.localTrack = track;
      this.changed();
      await room.localParticipant.publishTrack(track, { source: this.micSource });
      if (canceled()) {
        if (!stopCapture(track) && room === this.room) this.leave();
        if (this.localTrack === track) this.localTrack = null;
        await room.localParticipant.unpublishTrack(track, true);
      } else if (!this.microphone) {
        this.error = 'voice.micStopped';
        await this.mute();
      }
    } catch (error) {
      if (!stopCapture(track) && room === this.room) this.leave();
      if (track && this.localTrack === track) {
        const attached = room.localParticipant.getTrackPublication(this.micSource)?.track === track;
        this.localTrack = null;
        if (attached) {
          try {
            await room.localParticipant.unpublishTrack(track, true);
          } catch {
            if (room === this.room) this.leave();
          }
        }
      }
      if (room === this.room && !canceled())
        this.error = ['NotAllowedError', 'PermissionDeniedError', 'SecurityError'].includes(
          error?.name
        )
          ? 'voice.denied'
          : 'voice.micError';
    } finally {
      if (this.startingCapture === captureGeneration) {
        this.startingCapture = null;
        this.changed();
      }
    }
  }

  async startHold() {
    if (this.holding || this.microphone || this.micBusy || this.deaf || this.state !== 'connected')
      return;
    this.holding = true;
    const hold = ++this.holdGeneration;
    this.changed();
    await this.toggleMic(true);
    if (hold === this.holdGeneration && !this.microphone) {
      this.holding = false;
      this.changed();
    }
  }

  endHold() {
    if (!this.holding) return;
    this.holding = false;
    this.holdGeneration++;
    this.mute();
    this.changed();
  }

  setPeerLevel(id, value) {
    this.levels[id] = Math.max(0, Math.min(1, Number(value) || 0));
    this.applyOutput();
    this.changed();
  }
  flipPeerMute(id) {
    if (this.mutedPeers.has(id)) this.mutedPeers.delete(id);
    else this.mutedPeers.add(id);
    this.applyOutput();
    this.changed();
  }

  async mute(alreadyUnpublished = false) {
    const generation = ++this.captureGeneration;
    const room = this.room,
      track = this.localTrack;
    this.localTrack = null;
    if (track) this.retiringTrack = track;
    try {
      if (!stopCapture(track)) throw Error('Capture remains active');
      if (room && track && !alreadyUnpublished)
        await room.localParticipant.unpublishTrack(track, true);
    } catch {
      if (room === this.room && generation === this.captureGeneration) {
        this.leave();
        this.error = 'voice.disconnected';
      }
    } finally {
      if (this.retiringTrack === track) this.retiringTrack = null;
      this.changed();
    }
  }

  async toggleDeaf() {
    this.deaf = !this.deaf;
    this.applyOutput();
    this.changed();
    if (this.deaf) {
      this.holding = false;
      this.holdGeneration++;
      await this.mute();
    }
  }

  setVolume(value) {
    this.volume = Math.max(0, Math.min(1, Number(value) || 0));
    this.applyOutput();
    this.changed();
  }

  applyOutput() {
    for (const element of this.audioHost.querySelectorAll('audio')) {
      const id = element.dataset.voiceMember;
      element.muted = this.deaf || this.mutedPeers.has(id);
      element.volume = this.volume * (this.levels[id] ?? 1);
    }
    for (const p of this.room?.remoteParticipants.values() || [])
      p.setVolume(
        this.deaf || this.mutedPeers.has(p.identity)
          ? 0
          : this.volume * (this.levels[p.identity] ?? 1)
      );
  }

  async unlock() {
    try {
      await this.room?.startAudio();
    } catch {
      this.error = 'voice.playbackError';
    }
    this.changed();
  }

  leave() {
    this.generation++;
    this.captureGeneration++;
    this.holding = false;
    this.holdGeneration++;
    this.grantRequest?.abort();
    const previous = this.room;
    stopCapture(this.localTrack);
    this.localTrack = null;
    this.room = null;
    this.state = 'left';
    this.startingCapture = null;
    this.retiringTrack = null;
    this.deaf = false;
    this.speakers.clear();
    this.error = null;
    for (const identity of this.attached.keys()) this.detachPeer(identity);
    this.audioHost.textContent = '';
    if (previous) previous.disconnect(true).catch(() => {});
    this.changed();
  }
}
