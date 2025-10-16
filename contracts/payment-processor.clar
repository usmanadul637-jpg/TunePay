;; TunePay Payment Processor Contract
;; Handles payments, streaming fees, and royalty distributions

;; =============================================================================
;; ERROR CONSTANTS
;; =============================================================================

(define-constant ERR_NOT_AUTHORIZED u200)
(define-constant ERR_INSUFFICIENT_BALANCE u201)
(define-constant ERR_PAYMENT_NOT_FOUND u202)
(define-constant ERR_INVALID_AMOUNT u203)
(define-constant ERR_ALREADY_PROCESSED u204)
(define-constant ERR_INVALID_FEE u205)
(define-constant ERR_TRANSFER_FAILED u206)
(define-constant ERR_SONG_NOT_FOUND u207)
(define-constant ERR_WITHDRAWAL_FAILED u208)

;; =============================================================================
;; DATA CONSTANTS
;; =============================================================================

(define-constant CONTRACT_OWNER tx-sender)
(define-constant PLATFORM_FEE_BASIS_POINTS u500)  ;; 5% platform fee
(define-constant MIN_STREAM_PAYMENT u1000)         ;; 0.001 STX minimum
(define-constant MAX_PLATFORM_FEE u1000)          ;; 10% maximum platform fee
(define-constant MIN_WITHDRAWAL_AMOUNT u100000)    ;; 0.1 STX minimum withdrawal

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Payment transaction records
(define-map payments
  uint
  {
    payer: principal,
    amount: uint,
    song-id: uint,
    artist: principal,
    platform-fee: uint,
    artist-royalty: uint,
    timestamp: uint,
    processed: bool
  }
)

;; Artist balance tracking
(define-map artist-balances
  principal
  {
    available-balance: uint,
    total-earned: uint,
    total-withdrawn: uint,
    last-payment: uint
  }
)

;; Platform revenue tracking
(define-map platform-revenue
  uint  ;; block height as key for tracking over time
  {
    total-fees: uint,
    payment-count: uint,
    timestamp: uint
  }
)

;; Withdrawal history
(define-map withdrawals
  uint
  {
    artist: principal,
    amount: uint,
    timestamp: uint,
    status: (string-ascii 20)
  }
)

;; Song payment rates (per stream)
(define-map song-payment-rates
  uint  ;; song-id
  uint  ;; payment amount per stream
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var next-payment-id uint u1)
(define-data-var next-withdrawal-id uint u1)
(define-data-var total-platform-revenue uint u0)
(define-data-var default-stream-rate uint u1000) ;; 0.001 STX per stream
(define-data-var platform-fee-rate uint PLATFORM_FEE_BASIS_POINTS)
(define-data-var contract-active bool true)

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Calculate platform fee from payment amount
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-rate)) u10000)
)

;; Calculate artist royalty after platform fee
(define-private (calculate-artist-royalty (amount uint))
  (- amount (calculate-platform-fee amount))
)

;; Validate payment amount
(define-private (valid-payment-amount (amount uint))
  (>= amount MIN_STREAM_PAYMENT)
)

;; Update artist balance
(define-private (update-artist-balance (artist principal) (amount uint))
  (begin
    (match (map-get? artist-balances artist)
      balance-data
      (map-set artist-balances artist
        (merge balance-data
          {
            available-balance: (+ (get available-balance balance-data) amount),
            total-earned: (+ (get total-earned balance-data) amount),
            last-payment: stacks-block-height
          }
        )
      )
      ;; Create new balance entry if artist doesn't exist
      (map-set artist-balances artist
        {
          available-balance: amount,
          total-earned: amount,
          total-withdrawn: u0,
          last-payment: stacks-block-height
        }
      )
    )
    true
  )
)

;; Record platform revenue
(define-private (record-platform-revenue (fee-amount uint))
  (let
    (
      (current-block stacks-block-height)
    )
    (begin
      (match (map-get? platform-revenue current-block)
        revenue-data
        (map-set platform-revenue current-block
          (merge revenue-data
            {
              total-fees: (+ (get total-fees revenue-data) fee-amount),
              payment-count: (+ (get payment-count revenue-data) u1)
            }
          )
        )
        (map-set platform-revenue current-block
          {
            total-fees: fee-amount,
            payment-count: u1,
            timestamp: current-block
          }
        )
      )
      (var-set total-platform-revenue (+ (var-get total-platform-revenue) fee-amount))
      true
    )
  )
)

;; Get payment rate for a song (or default rate)
(define-private (get-song-payment-rate (song-id uint))
  (default-to (var-get default-stream-rate) (map-get? song-payment-rates song-id))
)

;; =============================================================================
;; PUBLIC FUNCTIONS - PAYMENT PROCESSING
;; =============================================================================

;; Process a streaming payment
(define-public (process-payment (song-id uint) (artist principal))
  (let
    (
      (payment-id (var-get next-payment-id))
      (payment-amount (get-song-payment-rate song-id))
      (platform-fee (calculate-platform-fee payment-amount))
      (artist-royalty (calculate-artist-royalty payment-amount))
      (payer tx-sender)
      (current-time stacks-block-height)
    )
    (if (and 
          (var-get contract-active)
          (valid-payment-amount payment-amount)
          (>= (stx-get-balance payer) payment-amount)
        )
      (match (stx-transfer? payment-amount payer (as-contract tx-sender))
        success
        (begin
          ;; Record payment
          (map-set payments payment-id
            {
              payer: payer,
              amount: payment-amount,
              song-id: song-id,
              artist: artist,
              platform-fee: platform-fee,
              artist-royalty: artist-royalty,
              timestamp: current-time,
              processed: true
            }
          )
          
          ;; Update artist balance
          (update-artist-balance artist artist-royalty)
          
          ;; Record platform revenue
          (record-platform-revenue platform-fee)
          
          ;; Update counters
          (var-set next-payment-id (+ payment-id u1))
          
          (ok payment-id)
        )
        error (err ERR_TRANSFER_FAILED)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Batch process multiple payments (for efficiency)
(define-public (batch-process-payments (payments-data (list 10 {song-id: uint, artist: principal})))
  (if (var-get contract-active)
    (ok (len payments-data))  ;; Simplified - just return count for now
    (err ERR_NOT_AUTHORIZED)
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - ARTIST WITHDRAWALS
;; =============================================================================

;; Artist withdrawal function
(define-public (withdraw-earnings (amount uint))
  (let
    (
      (artist tx-sender)
      (withdrawal-id (var-get next-withdrawal-id))
      (current-time stacks-block-height)
    )
    (if (and 
          (var-get contract-active)
          (>= amount MIN_WITHDRAWAL_AMOUNT)
        )
      (match (map-get? artist-balances artist)
        balance-data
        (if (>= (get available-balance balance-data) amount)
          (match (as-contract (stx-transfer? amount tx-sender artist))
            success
            (begin
              ;; Update artist balance
              (map-set artist-balances artist
                (merge balance-data
                  {
                    available-balance: (- (get available-balance balance-data) amount),
                    total-withdrawn: (+ (get total-withdrawn balance-data) amount)
                  }
                )
              )
              
              ;; Record withdrawal
              (map-set withdrawals withdrawal-id
                {
                  artist: artist,
                  amount: amount,
                  timestamp: current-time,
                  status: "completed"
                }
              )
              
              (var-set next-withdrawal-id (+ withdrawal-id u1))
              (ok withdrawal-id)
            )
            error (err ERR_WITHDRAWAL_FAILED)
          )
          (err ERR_INSUFFICIENT_BALANCE)
        )
        (err ERR_INSUFFICIENT_BALANCE)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - ADMINISTRATIVE
;; =============================================================================

;; Set custom payment rate for a song
(define-public (set-song-payment-rate (song-id uint) (rate uint))
  (if (and
        (is-eq tx-sender CONTRACT_OWNER)
        (valid-payment-amount rate)
      )
    (begin
      (map-set song-payment-rates song-id rate)
      (ok true)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; Update default stream rate
(define-public (update-default-stream-rate (new-rate uint))
  (if (and
        (is-eq tx-sender CONTRACT_OWNER)
        (valid-payment-amount new-rate)
      )
    (begin
      (var-set default-stream-rate new-rate)
      (ok new-rate)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; Update platform fee rate
(define-public (set-platform-fee (fee-basis-points uint))
  (if (and
        (is-eq tx-sender CONTRACT_OWNER)
        (<= fee-basis-points MAX_PLATFORM_FEE)
      )
    (begin
      (var-set platform-fee-rate fee-basis-points)
      (ok fee-basis-points)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; Emergency pause/unpause contract
(define-public (toggle-contract-status)
  (if (is-eq tx-sender CONTRACT_OWNER)
    (begin
      (var-set contract-active (not (var-get contract-active)))
      (ok (var-get contract-active))
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get payment information
(define-read-only (get-payment-info (payment-id uint))
  (map-get? payments payment-id)
)

;; Get artist balance
(define-read-only (get-artist-balance (artist principal))
  (map-get? artist-balances artist)
)

;; Get withdrawal information
(define-read-only (get-withdrawal-info (withdrawal-id uint))
  (map-get? withdrawals withdrawal-id)
)

;; Get platform revenue for a specific block
(define-read-only (get-platform-revenue (target-block uint))
  (map-get? platform-revenue target-block)
)

;; Get song payment rate
(define-read-only (get-song-rate (song-id uint))
  (some (get-song-payment-rate song-id))
)

;; Get contract configuration
(define-read-only (get-contract-config)
  {
    default-stream-rate: (var-get default-stream-rate),
    platform-fee-rate: (var-get platform-fee-rate),
    contract-active: (var-get contract-active),
    total-platform-revenue: (var-get total-platform-revenue),
    next-payment-id: (var-get next-payment-id),
    min-withdrawal: MIN_WITHDRAWAL_AMOUNT
  }
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-payments: (- (var-get next-payment-id) u1),
    total-withdrawals: (- (var-get next-withdrawal-id) u1),
    total-platform-revenue: (var-get total-platform-revenue),
    contract-balance: (stx-get-balance (as-contract tx-sender))
  }
)

