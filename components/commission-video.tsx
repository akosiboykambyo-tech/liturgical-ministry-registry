"use client";
import Image from "next/image";
import { useEffect, useRef, useState } from "react";

type Connection = EventTarget & {saveData?: boolean; effectiveType?: string};

export function CommissionVideo() {
  const videoRef = useRef<HTMLVideoElement>(null);
  const userPaused = useRef(false);
  const [playing, setPlaying] = useState(false);
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState(false);
  const playRef = useRef<() => void>(() => {});
  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
    const mobile = window.matchMedia("(max-width:900px)");
    const connection = (navigator as Navigator & { connection?: Connection }).connection;
    const constrained = () => Boolean(connection?.saveData || ["slow-2g","2g"].includes(connection?.effectiveType ?? ""));
    const preferMobile = () => mobile.matches || constrained() || connection?.effectiveType === "3g";
    let disposed = false;
    let pending = false;
    let sourceSet = false;
    let error = false;
    userPaused.current = reduce.matches || constrained();
    const play = async () => {
      if (disposed || error || pending || document.hidden) return;
      if (!sourceSet) {
        video.src = preferMobile() ? "/cowl/hero-720p.mp4" : "/cowl/hero-1080p.mp4";
        sourceSet = true;
      }
      pending = true;
      try {
        await video.play();
        if (!disposed && (userPaused.current || document.hidden)) video.pause();
      } catch {
        if (!disposed) { userPaused.current = true; setPlaying(false); }
      } finally { pending = false; }
    };
    playRef.current = () => { void play(); };
    const onPlaying = () => { if (!disposed) { setPlaying(true); setReady(true); } };
    const onPause = () => { if (!disposed) setPlaying(false); };
    const onError = () => { if (!disposed) { error = true; setReady(false); setPlaying(false); setFailed(true); } };
    const onVisibility = () => { if (document.hidden) video.pause(); else if (!userPaused.current) void play(); };
    const onPreference = () => { if (reduce.matches || constrained()) { userPaused.current = true; video.pause(); } };
    video.addEventListener("playing", onPlaying);
    video.addEventListener("pause", onPause);
    video.addEventListener("error", onError);
    document.addEventListener("visibilitychange", onVisibility);
    reduce.addEventListener("change", onPreference);
    connection?.addEventListener("change", onPreference);
    if (!userPaused.current) void play();
    return () => {
      disposed = true;
      video.removeEventListener("playing", onPlaying);
      video.removeEventListener("pause", onPause);
      video.removeEventListener("error", onError);
      document.removeEventListener("visibilitychange", onVisibility);
      reduce.removeEventListener("change", onPreference);
      connection?.removeEventListener("change", onPreference);
      video.pause();
      video.removeAttribute("src");
      video.load();
      playRef.current = () => {};
    };
  }, []);
  function toggle() {
    const video = videoRef.current;
    if (!video || failed) return;
    if (video.paused) { userPaused.current = false; playRef.current(); }
    else { userPaused.current = true; video.pause(); }
  }
  return <>
    <div className="commission-media" aria-hidden="true">
      <Image unoptimized priority fill src="/cowl/hero-poster.jpg" alt="" />
      <video ref={videoRef} muted playsInline loop preload="none" tabIndex={-1} aria-hidden="true" data-ready={ready} />
    </div>
    <button className="commission-motion" type="button" onClick={toggle} disabled={failed}>
      {failed ? "Video unavailable" : playing ? "Pause video" : "Play video"}
    </button>
  </>;
}
