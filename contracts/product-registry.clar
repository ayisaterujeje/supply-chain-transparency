;; Product Registry Contract
;; Registry for tracking product authenticity and origin in supply chain
;; Provides comprehensive product metadata and lifecycle management

;; Constants and Error Codes
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-PRODUCT-NOT-FOUND (err u101))
(define-constant ERR-PRODUCT-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-INVALID-MANUFACTURER (err u104))
(define-constant ERR-INVALID-BATCH (err u105))
(define-constant ERR-CERTIFICATE-EXISTS (err u106))
(define-constant ERR-INVALID-LOCATION (err u107))
(define-constant ERR-PRODUCT-RECALLED (err u108))
(define-constant ERR-EXPIRED-PRODUCT (err u109))

;; Product Status Constants
(define-constant STATUS-MANUFACTURED u0)
(define-constant STATUS-IN-TRANSIT u1)
(define-constant STATUS-WAREHOUSED u2)
(define-constant STATUS-RETAIL u3)
(define-constant STATUS-SOLD u4)
(define-constant STATUS-RETURNED u5)
(define-constant STATUS-RECALLED u6)
(define-constant STATUS-EXPIRED u7)

;; Data Variables
(define-data-var next-product-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-products uint u0)
(define-data-var total-manufacturers uint u0)

;; Data Maps
(define-map products 
  uint ;; product-id
  {
    manufacturer: principal,
    product-name: (string-ascii 100),
    batch-number: (string-ascii 50),
    manufacture-date: uint,
    expiry-date: (optional uint),
    current-status: uint,
    current-location: (string-ascii 100),
    category: (string-ascii 50),
    description: (string-ascii 500),
    created-at: uint,
    last-updated: uint
  }
)

(define-map product-history
  {product-id: uint, timestamp: uint}
  {
    status: uint,
    location: (string-ascii 100),
    updated-by: principal,
    notes: (string-ascii 200)
  }
)

(define-map manufacturers
  principal
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    location: (string-ascii 100),
    verified: bool,
    registration-date: uint
  }
)

(define-map quality-certificates
  {product-id: uint, cert-id: (string-ascii 50)}
  {
    issuer: (string-ascii 100),
    issue-date: uint,
    expiry-date: (optional uint),
    certificate-type: (string-ascii 50),
    status: bool ;; true = active, false = revoked
  }
)

(define-map batch-info
  (string-ascii 50) ;; batch-number
  {
    manufacturer: principal,
    production-date: uint,
    total-quantity: uint,
    raw-materials: (string-ascii 300),
    quality-grade: (string-ascii 20)
  }
)

(define-map authorized-updaters principal bool)
(define-map product-recalls {product-id: uint, recall-id: uint} 
  {
    reason: (string-ascii 200),
    issued-by: principal,
    recall-date: uint,
    severity-level: uint
  }
)

;; Private Functions
(define-private (is-valid-status (status uint))
  (or 
    (is-eq status STATUS-MANUFACTURED)
    (is-eq status STATUS-IN-TRANSIT)
    (is-eq status STATUS-WAREHOUSED)
    (is-eq status STATUS-RETAIL)
    (is-eq status STATUS-SOLD)
    (is-eq status STATUS-RETURNED)
    (is-eq status STATUS-RECALLED)
    (is-eq status STATUS-EXPIRED)
  )
)

(define-private (is-authorized-updater (user principal))
  (or 
    (is-eq user CONTRACT-OWNER)
    (default-to false (map-get? authorized-updaters user))
  )
)

(define-private (is-manufacturer-verified (manufacturer principal))
  (match (map-get? manufacturers manufacturer)
    manufacturer-data (get verified manufacturer-data)
    false
  )
)

(define-private (product-exists (product-id uint))
  (is-some (map-get? products product-id))
)

(define-private (record-status-change (product-id uint) (new-status uint) (location (string-ascii 100)) (notes (string-ascii 200)))
  (let
    (
      (timestamp block-height)
    )
    (map-set product-history {product-id: product-id, timestamp: timestamp} {
      status: new-status,
      location: location,
      updated-by: tx-sender,
      notes: notes
    })
    (ok true)
  )
)

;; Public Functions

;; Register a new manufacturer
(define-public (register-manufacturer (name (string-ascii 100)) (license-number (string-ascii 50)) (location (string-ascii 100)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (map-set manufacturers tx-sender {
      name: name,
      license-number: license-number,
      location: location,
      verified: false,
      registration-date: block-height
    })
    (var-set total-manufacturers (+ (var-get total-manufacturers) u1))
    (print {action: "manufacturer-registered", manufacturer: tx-sender, name: name})
    (ok true)
  )
)

;; Verify a manufacturer (admin only)
(define-public (verify-manufacturer (manufacturer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-some (map-get? manufacturers manufacturer)) ERR-INVALID-MANUFACTURER)
    (let
      (
        (manufacturer-data (unwrap! (map-get? manufacturers manufacturer) ERR-INVALID-MANUFACTURER))
      )
      (map-set manufacturers manufacturer (merge manufacturer-data {verified: true}))
      (print {action: "manufacturer-verified", manufacturer: manufacturer})
      (ok true)
    )
  )
)

;; Register a new product
(define-public (register-product 
  (product-name (string-ascii 100))
  (batch-number (string-ascii 50))
  (manufacture-date uint)
  (expiry-date (optional uint))
  (location (string-ascii 100))
  (category (string-ascii 50))
  (description (string-ascii 500))
)
  (let
    (
      (product-id (var-get next-product-id))
    )
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-manufacturer-verified tx-sender) ERR-INVALID-MANUFACTURER)
    
    ;; Create product record
    (map-set products product-id {
      manufacturer: tx-sender,
      product-name: product-name,
      batch-number: batch-number,
      manufacture-date: manufacture-date,
      expiry-date: expiry-date,
      current-status: STATUS-MANUFACTURED,
      current-location: location,
      category: category,
      description: description,
      created-at: block-height,
      last-updated: block-height
    })
    
    ;; Record initial status
    (unwrap-panic (record-status-change product-id STATUS-MANUFACTURED location "Product manufactured and registered"))
    
    ;; Update counters
    (var-set next-product-id (+ product-id u1))
    (var-set total-products (+ (var-get total-products) u1))
    
    (print {
      action: "product-registered",
      product-id: product-id,
      manufacturer: tx-sender,
      product-name: product-name,
      batch-number: batch-number
    })
    (ok product-id)
  )
)

;; Update product status and location
(define-public (update-product-status 
  (product-id uint) 
  (new-status uint) 
  (new-location (string-ascii 100))
  (notes (string-ascii 200))
)
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-authorized-updater tx-sender) ERR-UNAUTHORIZED)
    (asserts! (is-valid-status new-status) ERR-INVALID-STATUS)
    (asserts! (product-exists product-id) ERR-PRODUCT-NOT-FOUND)
    
    (let
      (
        (product-data (unwrap! (map-get? products product-id) ERR-PRODUCT-NOT-FOUND))
      )
      ;; Check if product is not recalled
      (asserts! (not (is-eq (get current-status product-data) STATUS-RECALLED)) ERR-PRODUCT-RECALLED)
      
      ;; Update product record
      (map-set products product-id (merge product-data {
        current-status: new-status,
        current-location: new-location,
        last-updated: block-height
      }))
      
      ;; Record status change
      (unwrap-panic (record-status-change product-id new-status new-location notes))
      
      (print {
        action: "product-status-updated",
        product-id: product-id,
        new-status: new-status,
        location: new-location,
        updated-by: tx-sender
      })
      (ok true)
    )
  )
)

;; Add quality certificate to product
(define-public (add-quality-certificate
  (product-id uint)
  (cert-id (string-ascii 50))
  (issuer (string-ascii 100))
  (expiry-date (optional uint))
  (certificate-type (string-ascii 50))
)
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-authorized-updater tx-sender) ERR-UNAUTHORIZED)
    (asserts! (product-exists product-id) ERR-PRODUCT-NOT-FOUND)
    (asserts! (is-none (map-get? quality-certificates {product-id: product-id, cert-id: cert-id})) ERR-CERTIFICATE-EXISTS)
    
    (map-set quality-certificates {product-id: product-id, cert-id: cert-id} {
      issuer: issuer,
      issue-date: block-height,
      expiry-date: expiry-date,
      certificate-type: certificate-type,
      status: true
    })
    
    (print {
      action: "certificate-added",
      product-id: product-id,
      cert-id: cert-id,
      issuer: issuer,
      type: certificate-type
    })
    (ok true)
  )
)

;; Register batch information
(define-public (register-batch
  (batch-number (string-ascii 50))
  (production-date uint)
  (total-quantity uint)
  (raw-materials (string-ascii 300))
  (quality-grade (string-ascii 20))
)
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-manufacturer-verified tx-sender) ERR-INVALID-MANUFACTURER)
    
    (map-set batch-info batch-number {
      manufacturer: tx-sender,
      production-date: production-date,
      total-quantity: total-quantity,
      raw-materials: raw-materials,
      quality-grade: quality-grade
    })
    
    (print {
      action: "batch-registered",
      batch-number: batch-number,
      manufacturer: tx-sender,
      quantity: total-quantity
    })
    (ok true)
  )
)

;; Issue product recall
(define-public (issue-recall
  (product-id uint)
  (recall-id uint)
  (reason (string-ascii 200))
  (severity-level uint)
)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (product-exists product-id) ERR-PRODUCT-NOT-FOUND)
    
    (let
      (
        (product-data (unwrap! (map-get? products product-id) ERR-PRODUCT-NOT-FOUND))
      )
      ;; Update product status to recalled
      (map-set products product-id (merge product-data {
        current-status: STATUS-RECALLED,
        last-updated: block-height
      }))
      
      ;; Record recall information
      (map-set product-recalls {product-id: product-id, recall-id: recall-id} {
        reason: reason,
        issued-by: tx-sender,
        recall-date: block-height,
        severity-level: severity-level
      })
      
      ;; Record status change
      (unwrap-panic (record-status-change product-id STATUS-RECALLED "Recall Location" reason))
      
      (print {
        action: "product-recalled",
        product-id: product-id,
        recall-id: recall-id,
        reason: reason,
        severity: severity-level
      })
      (ok true)
    )
  )
)

;; Administrative Functions
(define-public (add-authorized-updater (user principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set authorized-updaters user true)
    (print {action: "updater-authorized", user: user})
    (ok true)
  )
)

(define-public (remove-authorized-updater (user principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-delete authorized-updaters user)
    (print {action: "updater-removed", user: user})
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-paused true)
    (print {action: "contract-paused"})
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-paused false)
    (print {action: "contract-unpaused"})
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-product-info (product-id uint))
  (map-get? products product-id)
)

(define-read-only (get-manufacturer-info (manufacturer principal))
  (map-get? manufacturers manufacturer)
)

(define-read-only (get-batch-info (batch-number (string-ascii 50)))
  (map-get? batch-info batch-number)
)

(define-read-only (get-quality-certificate (product-id uint) (cert-id (string-ascii 50)))
  (map-get? quality-certificates {product-id: product-id, cert-id: cert-id})
)

(define-read-only (get-product-history (product-id uint) (timestamp uint))
  (map-get? product-history {product-id: product-id, timestamp: timestamp})
)

(define-read-only (get-recall-info (product-id uint) (recall-id uint))
  (map-get? product-recalls {product-id: product-id, recall-id: recall-id})
)

(define-read-only (verify-authenticity (product-id uint))
  (match (map-get? products product-id)
    product-data 
      (let
        (
          (manufacturer (get manufacturer product-data))
          (is-verified (is-manufacturer-verified manufacturer))
          (is-not-recalled (not (is-eq (get current-status product-data) STATUS-RECALLED)))
        )
        (ok {
          authentic: (and is-verified is-not-recalled),
          verified-manufacturer: is-verified,
          not-recalled: is-not-recalled,
          current-status: (get current-status product-data)
        })
      )
    (err ERR-PRODUCT-NOT-FOUND)
  )
)

(define-read-only (get-contract-stats)
  {
    total-products: (var-get total-products),
    total-manufacturers: (var-get total-manufacturers),
    next-product-id: (var-get next-product-id),
    contract-paused: (var-get contract-paused)
  }
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (is-updater-authorized (user principal))
  (or 
    (is-eq user CONTRACT-OWNER)
    (default-to false (map-get? authorized-updaters user))
  )
)


;; title: product-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

