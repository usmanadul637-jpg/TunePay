;; TunePay Royalty Manager Contract
;; Manages artist registrations, song submissions, and royalty tracking

;; =============================================================================
;; ERROR CONSTANTS
;; =============================================================================

(define-constant ERR_NOT_AUTHORIZED u100)
(define-constant ERR_ARTIST_NOT_FOUND u101)
(define-constant ERR_ARTIST_ALREADY_EXISTS u102)
(define-constant ERR_SONG_NOT_FOUND u103)
(define-constant ERR_INVALID_ROYALTY_RATE u104)
(define-constant ERR_INVALID_DURATION u105)
(define-constant ERR_INVALID_INPUT u106)
(define-constant ERR_SONG_ALREADY_EXISTS u107)
(define-constant ERR_INSUFFICIENT_BALANCE u108)

;; =============================================================================
;; DATA CONSTANTS
;; =============================================================================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_ROYALTY_RATE u10000) ;; 100% in basis points
(define-constant MIN_ROYALTY_RATE u100)   ;; 1% in basis points
(define-constant MAX_SONG_DURATION u3600) ;; 60 minutes in seconds
(define-constant MIN_SONG_DURATION u30)   ;; 30 seconds minimum

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Artist profile information
(define-map artists 
  principal
  {
    name: (string-ascii 100),
    bio: (string-ascii 500),
    registered-at: uint,
    total-songs: uint,
    total-streams: uint,
    total-revenue: uint,
    active: bool
  }
)

;; Song information and metadata
(define-map songs
  uint
  {
    artist: principal,
    title: (string-ascii 200),
    genre: (string-ascii 50),
    duration: uint,
    royalty-rate: uint,
    created-at: uint,
    total-streams: uint,
    total-revenue: uint,
    active: bool
  }
)

;; Streaming events for analytics
(define-map streaming-events
  { song-id: uint, stream-id: uint }
  {
    listener: principal,
    timestamp: uint,
    payment-amount: uint
  }
)

;; Song ownership verification
(define-map song-ownership
  uint
  principal
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var next-song-id uint u1)
(define-data-var next-stream-id uint u1)
(define-data-var total-registered-artists uint u0)
(define-data-var total-songs-registered uint u0)
(define-data-var platform-active bool true)

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Validate artist name
(define-private (valid-artist-name (name (string-ascii 100)))
  (and 
    (> (len name) u0)
    (<= (len name) u100)
  )
)

;; Validate song title
(define-private (valid-song-title (title (string-ascii 200)))
  (and 
    (> (len title) u0)
    (<= (len title) u200)
  )
)

;; Validate royalty rate (in basis points)
(define-private (valid-royalty-rate (rate uint))
  (and 
    (>= rate MIN_ROYALTY_RATE)
    (<= rate MAX_ROYALTY_RATE)
  )
)

;; Validate song duration
(define-private (valid-duration (duration uint))
  (and 
    (>= duration MIN_SONG_DURATION)
    (<= duration MAX_SONG_DURATION)
  )
)

;; Check if artist is registered and active
(define-private (is-artist-active (artist principal))
  (match (map-get? artists artist)
    artist-data (get active artist-data)
    false
  )
)

;; Check if song exists and is active
(define-private (is-song-active (song-id uint))
  (match (map-get? songs song-id)
    song-data (get active song-data)
    false
  )
)

;; Update artist statistics
(define-private (update-artist-stats (artist principal) (revenue-increase uint))
  (begin
    (match (map-get? artists artist)
      artist-data
      (map-set artists artist
        (merge artist-data
          {
            total-streams: (+ (get total-streams artist-data) u1),
            total-revenue: (+ (get total-revenue artist-data) revenue-increase)
          }
        )
      )
      false
    )
    true
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - ARTIST MANAGEMENT
;; =============================================================================

;; Register a new artist
(define-public (register-artist (name (string-ascii 100)) (bio (string-ascii 500)))
  (let 
    (
      (caller tx-sender)
      (current-time stacks-block-height)
    )
    (if (and 
          (var-get platform-active)
          (valid-artist-name name)
          (is-none (map-get? artists caller))
        )
      (begin
        (map-set artists caller
          {
            name: name,
            bio: bio,
            registered-at: current-time,
            total-songs: u0,
            total-streams: u0,
            total-revenue: u0,
            active: true
          }
        )
        (var-set total-registered-artists (+ (var-get total-registered-artists) u1))
        (ok caller)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Update artist profile
(define-public (update-artist-profile (name (string-ascii 100)) (bio (string-ascii 500)))
  (let
    (
      (caller tx-sender)
    )
    (if (and 
          (var-get platform-active)
          (valid-artist-name name)
          (is-artist-active caller)
        )
      (match (map-get? artists caller)
        artist-data
        (begin
          (map-set artists caller
            (merge artist-data
              {
                name: name,
                bio: bio
              }
            )
          )
          (ok true)
        )
        (err ERR_ARTIST_NOT_FOUND)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - SONG MANAGEMENT
;; =============================================================================

;; Submit a new song
(define-public (submit-song 
    (title (string-ascii 200))
    (genre (string-ascii 50))
    (duration uint)
    (royalty-rate uint)
  )
  (let
    (
      (caller tx-sender)
      (song-id (var-get next-song-id))
      (current-time stacks-block-height)
    )
    (if (and
          (var-get platform-active)
          (is-artist-active caller)
          (valid-song-title title)
          (valid-duration duration)
          (valid-royalty-rate royalty-rate)
        )
      (begin
        ;; Create the song
        (map-set songs song-id
          {
            artist: caller,
            title: title,
            genre: genre,
            duration: duration,
            royalty-rate: royalty-rate,
            created-at: current-time,
            total-streams: u0,
            total-revenue: u0,
            active: true
          }
        )
        
        ;; Set ownership
        (map-set song-ownership song-id caller)
        
        ;; Update artist song count
        (match (map-get? artists caller)
          artist-data
          (map-set artists caller
            (merge artist-data
              {
                total-songs: (+ (get total-songs artist-data) u1)
              }
            )
          )
          false
        )
        
        ;; Update global counters
        (var-set next-song-id (+ song-id u1))
        (var-set total-songs-registered (+ (var-get total-songs-registered) u1))
        
        (ok song-id)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Update song metadata (only by artist)
(define-public (update-song-metadata 
    (song-id uint)
    (title (string-ascii 200))
    (genre (string-ascii 50))
  )
  (let
    (
      (caller tx-sender)
    )
    (if (and
          (var-get platform-active)
          (valid-song-title title)
        )
      (match (map-get? songs song-id)
        song-data
        (if (is-eq caller (get artist song-data))
          (begin
            (map-set songs song-id
              (merge song-data
                {
                  title: title,
                  genre: genre
                }
              )
            )
            (ok true)
          )
          (err ERR_NOT_AUTHORIZED)
        )
        (err ERR_SONG_NOT_FOUND)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Record a streaming event
(define-public (record-stream (song-id uint) (listener principal) (payment-amount uint))
  (let
    (
      (stream-id (var-get next-stream-id))
      (current-time stacks-block-height)
    )
    (if (and
          (var-get platform-active)
          (is-song-active song-id)
        )
      (begin
        ;; Record the streaming event
        (map-set streaming-events
          { song-id: song-id, stream-id: stream-id }
          {
            listener: listener,
            timestamp: current-time,
            payment-amount: payment-amount
          }
        )
        
        ;; Update song statistics
        (match (map-get? songs song-id)
          song-data
          (begin
            (map-set songs song-id
              (merge song-data
                {
                  total-streams: (+ (get total-streams song-data) u1),
                  total-revenue: (+ (get total-revenue song-data) payment-amount)
                }
              )
            )
            ;; Update artist statistics
            (update-artist-stats (get artist song-data) payment-amount)
            (var-set next-stream-id (+ stream-id u1))
            (ok stream-id)
          )
          (err ERR_SONG_NOT_FOUND)
        )
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get artist information
(define-read-only (get-artist-info (artist principal))
  (map-get? artists artist)
)

;; Get song details
(define-read-only (get-song-details (song-id uint))
  (map-get? songs song-id)
)

;; Get song owner
(define-read-only (get-song-owner (song-id uint))
  (map-get? song-ownership song-id)
)

;; Get streaming event details
(define-read-only (get-streaming-event (song-id uint) (stream-id uint))
  (map-get? streaming-events { song-id: song-id, stream-id: stream-id })
)

;; Get total streams for a song
(define-read-only (get-total-streams (song-id uint))
  (match (map-get? songs song-id)
    song-data (some (get total-streams song-data))
    none
  )
)

;; Get total revenue for an artist
(define-read-only (get-artist-total-revenue (artist principal))
  (match (map-get? artists artist)
    artist-data (some (get total-revenue artist-data))
    none
  )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-artists: (var-get total-registered-artists),
    total-songs: (var-get total-songs-registered),
    platform-active: (var-get platform-active),
    next-song-id: (var-get next-song-id)
  }
)

