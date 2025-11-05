;; SealedVault - Digital Asset Provenance Ledger on Stacks
;; A smart contract for authenticating digital asset origins and ownership chains

;; Constants
(define-constant VAULT_MASTER tx-sender)
(define-constant ERR_FORBIDDEN (err u400))
(define-constant ERR_ASSET_REGISTERED (err u401))
(define-constant ERR_ASSET_UNKNOWN (err u402))
(define-constant ERR_FINGERPRINT_INVALID (err u403))
(define-constant ERR_FEE_INVALID (err u404))
(define-constant ERR_TRANSFER_ERROR (err u405))

;; Data Variables
(define-data-var registration-fee uint u3000000) ;; 3 STX in microSTX
(define-data-var assets-registered uint u0)
(define-data-var vault-enabled bool true)

;; Data Maps
(define-map asset-provenance 
  { asset-fingerprint: (buff 32) }
  {
    originator: principal,
    registration-time: uint,
    ledger-height: uint,
    provenance-note: (string-ascii 256),
    fee-recorded: uint
  }
)

(define-map originator-asset-count
  { originator: principal }
  { assets: uint }
)

(define-map asset-custodian
  { asset-fingerprint: (buff 32) }
  { custodian: principal }
)

;; Public Functions

;; Register digital asset provenance
(define-public (register-asset (asset-fingerprint (buff 32)) (provenance-note (string-ascii 256)))
  (let
    (
      (applicable-fee (var-get registration-fee))
      (height-current block-height)
      (time-current (unwrap! (get-block-info? time height-current) ERR_FINGERPRINT_INVALID))
    )
    (asserts! (var-get vault-enabled) ERR_FORBIDDEN)
    (asserts! (> (len asset-fingerprint) u0) ERR_FINGERPRINT_INVALID)
    (asserts! (is-none (map-get? asset-provenance { asset-fingerprint: asset-fingerprint })) ERR_ASSET_REGISTERED)
    
    ;; Collect registration fee
    (try! (stx-transfer? applicable-fee tx-sender (as-contract tx-sender)))
    
    ;; Record asset provenance
    (map-set asset-provenance
      { asset-fingerprint: asset-fingerprint }
      {
        originator: tx-sender,
        registration-time: time-current,
        ledger-height: height-current,
        provenance-note: provenance-note,
        fee-recorded: applicable-fee
      }
    )
    
    ;; Assign custodian
    (map-set asset-custodian
      { asset-fingerprint: asset-fingerprint }
      { custodian: tx-sender }
    )
    
    ;; Update originator count
    (map-set originator-asset-count
      { originator: tx-sender }
      { assets: (+ (query-originator-assets tx-sender) u1) }
    )
    
    ;; Update global count
    (var-set assets-registered (+ (var-get assets-registered) u1))
    
    (ok { 
      asset-fingerprint: asset-fingerprint,
      originator: tx-sender,
      registration-time: time-current,
      ledger-height: height-current
    })
  )
)

;; Authenticate asset provenance
(define-public (authenticate-asset (asset-fingerprint (buff 32)))
  (match (map-get? asset-provenance { asset-fingerprint: asset-fingerprint })
    provenance-data (ok provenance-data)
    ERR_ASSET_UNKNOWN
  )
)

;; Amend provenance note
(define-public (amend-provenance (asset-fingerprint (buff 32)) (updated-note (string-ascii 256)))
  (let
    (
      (existing-provenance (unwrap! (map-get? asset-provenance { asset-fingerprint: asset-fingerprint }) ERR_ASSET_UNKNOWN))
      (custodian-record (unwrap! (map-get? asset-custodian { asset-fingerprint: asset-fingerprint }) ERR_ASSET_UNKNOWN))
    )
    (asserts! (is-eq tx-sender (get custodian custodian-record)) ERR_FORBIDDEN)
    
    (map-set asset-provenance
      { asset-fingerprint: asset-fingerprint }
      (merge existing-provenance { provenance-note: updated-note })
    )
    
    (ok true)
  )
)

;; Batch register assets
(define-public (batch-register (asset-fingerprints (list 10 (buff 32))) (provenance-notes (list 10 (string-ascii 256))))
  (let
    (
      (aggregate-fee (* (var-get registration-fee) (len asset-fingerprints)))
    )
    (asserts! (var-get vault-enabled) ERR_FORBIDDEN)
    (asserts! (is-eq (len asset-fingerprints) (len provenance-notes)) ERR_FINGERPRINT_INVALID)
    
    ;; Collect aggregate fee
    (try! (stx-transfer? aggregate-fee tx-sender (as-contract tx-sender)))
    
    ;; Register all assets
    (ok (map handle-asset-registration asset-fingerprints provenance-notes))
  )
)

;; Admin Functions

;; Update registration fee
(define-public (update-registration-fee (revised-fee uint))
  (begin
    (asserts! (is-eq tx-sender VAULT_MASTER) ERR_FORBIDDEN)
    (asserts! (> revised-fee u0) ERR_FEE_INVALID)
    (var-set registration-fee revised-fee)
    (ok revised-fee)
  )
)

;; Toggle vault status
(define-public (toggle-vault (enabled bool))
  (begin
    (asserts! (is-eq tx-sender VAULT_MASTER) ERR_FORBIDDEN)
    (var-set vault-enabled enabled)
    (ok enabled)
  )
)

;; Collect accumulated fees
(define-public (collect-fees (volume uint) (receiver principal))
  (begin
    (asserts! (is-eq tx-sender VAULT_MASTER) ERR_FORBIDDEN)
    (try! (as-contract (stx-transfer? volume tx-sender receiver)))
    (ok volume)
  )
)

;; Read-only Functions

;; Query asset details
(define-read-only (query-asset-details (asset-fingerprint (buff 32)))
  (map-get? asset-provenance { asset-fingerprint: asset-fingerprint })
)

;; Query asset custodian
(define-read-only (query-asset-custodian (asset-fingerprint (buff 32)))
  (map-get? asset-custodian { asset-fingerprint: asset-fingerprint })
)

;; Verify asset registration
(define-read-only (is-asset-registered (asset-fingerprint (buff 32)))
  (is-some (map-get? asset-provenance { asset-fingerprint: asset-fingerprint }))
)

;; Query originator's assets
(define-read-only (query-originator-assets (originator principal))
  (default-to u0 (get assets (map-get? originator-asset-count { originator: originator })))
)

;; Query registration fee
(define-read-only (query-registration-fee)
  (var-get registration-fee)
)

;; Query total registered
(define-read-only (query-assets-registered)
  (var-get assets-registered)
)

;; Verify vault status
(define-read-only (is-vault-enabled)
  (var-get vault-enabled)
)

;; Query vault summary
(define-read-only (query-vault-summary)
  {
    master: VAULT_MASTER,
    assets-registered: (var-get assets-registered),
    registration-fee: (var-get registration-fee),
    enabled: (var-get vault-enabled)
  }
)

;; Private Functions

;; Helper for batch operations
(define-private (handle-asset-registration (asset-fingerprint (buff 32)) (provenance-note (string-ascii 256)))
  (let
    (
      (height-current block-height)
      (time-current (unwrap-panic (get-block-info? time height-current)))
    )
    (if (is-none (map-get? asset-provenance { asset-fingerprint: asset-fingerprint }))
      (begin
        (map-set asset-provenance
          { asset-fingerprint: asset-fingerprint }
          {
            originator: tx-sender,
            registration-time: time-current,
            ledger-height: height-current,
            provenance-note: provenance-note,
            fee-recorded: (var-get registration-fee)
          }
        )
        (map-set asset-custodian
          { asset-fingerprint: asset-fingerprint }
          { custodian: tx-sender }
        )
        (map-set originator-asset-count
          { originator: tx-sender }
          { assets: (+ (query-originator-assets tx-sender) u1) }
        )
        (var-set assets-registered (+ (var-get assets-registered) u1))
        { registered: true, fingerprint: asset-fingerprint }
      )
      { registered: false, fingerprint: asset-fingerprint }
    )
  )
)

;; Validation Functions

;; Validate fingerprint structure
(define-read-only (validate-fingerprint (asset-fingerprint (buff 32)))
  (and 
    (> (len asset-fingerprint) u0)
    (is-eq (len asset-fingerprint) u32)
  )
)

;; Query originator analytics
(define-read-only (query-originator-analytics (originator principal))
  {
    total-assets: (query-originator-assets originator),
    cumulative-fees: (* (query-originator-assets originator) (var-get registration-fee))
  }
)