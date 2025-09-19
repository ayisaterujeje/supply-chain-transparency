;; Ownership Transfer Contract
;; Smart contract for secure ownership transfers in supply chain
;; Manages multi-party approval workflows and chain of custody

;; Constants and Error Codes
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-PRODUCT-NOT-FOUND (err u201))
(define-constant ERR-TRANSFER-NOT-FOUND (err u202))
(define-constant ERR-TRANSFER-ALREADY-EXISTS (err u203))
(define-constant ERR-INVALID-RECIPIENT (err u204))
(define-constant ERR-TRANSFER-ALREADY-APPROVED (err u205))
(define-constant ERR-TRANSFER-NOT-APPROVED (err u206))
(define-constant ERR-TRANSFER-EXPIRED (err u207))
(define-constant ERR-NOT-CURRENT-OWNER (err u208))
(define-constant ERR-CANNOT-SELF-TRANSFER (err u209))
(define-constant ERR-TRANSFER-ALREADY-COMPLETED (err u210))
(define-constant ERR-INVALID-TRANSFER-CONDITIONS (err u211))

;; Transfer Status Constants
(define-constant TRANSFER-PENDING u0)
(define-constant TRANSFER-APPROVED u1)
(define-constant TRANSFER-COMPLETED u2)
(define-constant TRANSFER-CANCELLED u3)
(define-constant TRANSFER-EXPIRED u4)

;; Stakeholder Role Constants
(define-constant ROLE-MANUFACTURER u0)
(define-constant ROLE-DISTRIBUTOR u1)
(define-constant ROLE-RETAILER u2)
(define-constant ROLE-CONSUMER u3)
(define-constant ROLE-LOGISTICS u4)

;; Data Variables
(define-data-var next-transfer-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var total-transfers uint u0)
(define-data-var completed-transfers uint u0)
(define-data-var default-transfer-timeout uint u144) ;; ~24 hours in blocks

;; Data Maps
(define-map product-ownership
  uint ;; product-id
  {
    current-owner: principal,
    previous-owner: (optional principal),
    ownership-since: uint,
    role: uint,
    location: (string-ascii 100),
    custody-chain-length: uint
  }
)

(define-map transfer-requests
  uint ;; transfer-id
  {
    product-id: uint,
    current-owner: principal,
    new-owner: principal,
    transfer-location: (string-ascii 100),
    conditions: (string-ascii 300),
    status: uint,
    initiated-at: uint,
    expires-at: uint,
    approved-at: (optional uint),
    completed-at: (optional uint),
    logistics-provider: (optional principal)
  }
)

(define-map transfer-approvals
  {transfer-id: uint, approver: principal}
  {
    approved: bool,
    approval-date: uint,
    notes: (string-ascii 200)
  }
)

(define-map custody-history
  {product-id: uint, sequence: uint}
  {
    owner: principal,
    transfer-id: uint,
    from-location: (string-ascii 100),
    to-location: (string-ascii 100),
    transfer-date: uint,
    logistics-provider: (optional principal),
    verification-hash: (optional (buff 32))
  }
)

(define-map stakeholder-roles
  principal
  {
    role: uint,
    organization-name: (string-ascii 100),
    license-number: (optional (string-ascii 50)),
    location: (string-ascii 100),
    verified: bool,
    registration-date: uint
  }
)

(define-map authorized-logistics principal bool)
(define-map product-conditions
  uint ;; product-id
  {
    requires-cold-chain: bool,
    requires-signature: bool,
    requires-inspection: bool,
    max-transit-time: uint,
    special-handling: (string-ascii 200)
  }
)

;; Private Functions
(define-private (is-valid-transfer-status (status uint))
  (or
    (is-eq status TRANSFER-PENDING)
    (is-eq status TRANSFER-APPROVED)
    (is-eq status TRANSFER-COMPLETED)
    (is-eq status TRANSFER-CANCELLED)
    (is-eq status TRANSFER-EXPIRED)
  )
)

(define-private (is-valid-role (role uint))
  (or
    (is-eq role ROLE-MANUFACTURER)
    (is-eq role ROLE-DISTRIBUTOR)
    (is-eq role ROLE-RETAILER)
    (is-eq role ROLE-CONSUMER)
    (is-eq role ROLE-LOGISTICS)
  )
)

(define-private (is-current-owner (product-id uint) (user principal))
  (match (map-get? product-ownership product-id)
    ownership-data (is-eq (get current-owner ownership-data) user)
    false
  )
)

(define-private (is-authorized-logistics (provider principal))
  (default-to false (map-get? authorized-logistics provider))
)

(define-private (transfer-expired (transfer-id uint))
  (match (map-get? transfer-requests transfer-id)
    transfer-data (> block-height (get expires-at transfer-data))
    false
  )
)

(define-private (record-custody-change
  (product-id uint)
  (transfer-id uint)
  (from-owner principal)
  (to-owner principal)
  (from-location (string-ascii 100))
  (to-location (string-ascii 100))
  (logistics-provider (optional principal))
)
  (let
    (
      (ownership-data (unwrap! (map-get? product-ownership product-id) ERR-PRODUCT-NOT-FOUND))
      (sequence (get custody-chain-length ownership-data))
    )
    (map-set custody-history {product-id: product-id, sequence: sequence} {
      owner: to-owner,
      transfer-id: transfer-id,
      from-location: from-location,
      to-location: to-location,
      transfer-date: block-height,
      logistics-provider: logistics-provider,
      verification-hash: none
    })
    (ok true)
  )
)

;; Public Functions

;; Register stakeholder with role
(define-public (register-stakeholder
  (role uint)
  (organization-name (string-ascii 100))
  (license-number (optional (string-ascii 50)))
  (location (string-ascii 100))
)
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-valid-role role) ERR-UNAUTHORIZED)
    
    (map-set stakeholder-roles tx-sender {
      role: role,
      organization-name: organization-name,
      license-number: license-number,
      location: location,
      verified: false,
      registration-date: block-height
    })
    
    (print {
      action: "stakeholder-registered",
      stakeholder: tx-sender,
      role: role,
      organization: organization-name
    })
    (ok true)
  )
)

;; Verify stakeholder (admin only)
(define-public (verify-stakeholder (stakeholder principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (let
      (
        (stakeholder-data (unwrap! (map-get? stakeholder-roles stakeholder) ERR-UNAUTHORIZED))
      )
      (map-set stakeholder-roles stakeholder (merge stakeholder-data {verified: true}))
      (print {action: "stakeholder-verified", stakeholder: stakeholder})
      (ok true)
    )
  )
)

;; Initialize product ownership
(define-public (initialize-ownership
  (product-id uint)
  (initial-owner principal)
  (role uint)
  (location (string-ascii 100))
)
  (begin
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender initial-owner)) ERR-UNAUTHORIZED)
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? product-ownership product-id)) ERR-TRANSFER-ALREADY-EXISTS)
    (asserts! (is-valid-role role) ERR-UNAUTHORIZED)
    
    (map-set product-ownership product-id {
      current-owner: initial-owner,
      previous-owner: none,
      ownership-since: block-height,
      role: role,
      location: location,
      custody-chain-length: u0
    })
    
    (print {
      action: "ownership-initialized",
      product-id: product-id,
      owner: initial-owner,
      location: location
    })
    (ok true)
  )
)

;; Initiate ownership transfer
(define-public (initiate-transfer
  (product-id uint)
  (new-owner principal)
  (transfer-location (string-ascii 100))
  (conditions (string-ascii 300))
  (logistics-provider (optional principal))
)
  (let
    (
      (transfer-id (var-get next-transfer-id))
      (expires-at (+ block-height (var-get default-transfer-timeout)))
    )
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-current-owner product-id tx-sender) ERR-NOT-CURRENT-OWNER)
    (asserts! (not (is-eq tx-sender new-owner)) ERR-CANNOT-SELF-TRANSFER)
    
    ;; Validate logistics provider if specified
    (match logistics-provider
      provider (asserts! (is-authorized-logistics provider) ERR-UNAUTHORIZED)
      true
    )
    
    ;; Create transfer request
    (map-set transfer-requests transfer-id {
      product-id: product-id,
      current-owner: tx-sender,
      new-owner: new-owner,
      transfer-location: transfer-location,
      conditions: conditions,
      status: TRANSFER-PENDING,
      initiated-at: block-height,
      expires-at: expires-at,
      approved-at: none,
      completed-at: none,
      logistics-provider: logistics-provider
    })
    
    ;; Update counters
    (var-set next-transfer-id (+ transfer-id u1))
    (var-set total-transfers (+ (var-get total-transfers) u1))
    
    (print {
      action: "transfer-initiated",
      transfer-id: transfer-id,
      product-id: product-id,
      from: tx-sender,
      to: new-owner,
      location: transfer-location
    })
    (ok transfer-id)
  )
)

;; Approve transfer (by new owner)
(define-public (approve-transfer (transfer-id uint) (notes (string-ascii 200)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (not (transfer-expired transfer-id)) ERR-TRANSFER-EXPIRED)
    
    (let
      (
        (transfer-data (unwrap! (map-get? transfer-requests transfer-id) ERR-TRANSFER-NOT-FOUND))
      )
      (asserts! (is-eq (get new-owner transfer-data) tx-sender) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get status transfer-data) TRANSFER-PENDING) ERR-TRANSFER-ALREADY-APPROVED)
      
      ;; Record approval
      (map-set transfer-approvals {transfer-id: transfer-id, approver: tx-sender} {
        approved: true,
        approval-date: block-height,
        notes: notes
      })
      
      ;; Update transfer status
      (map-set transfer-requests transfer-id (merge transfer-data {
        status: TRANSFER-APPROVED,
        approved-at: (some block-height)
      }))
      
      (print {
        action: "transfer-approved",
        transfer-id: transfer-id,
        approved-by: tx-sender,
        notes: notes
      })
      (ok true)
    )
  )
)

;; Complete ownership transfer
(define-public (complete-transfer (transfer-id uint))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (not (transfer-expired transfer-id)) ERR-TRANSFER-EXPIRED)
    
    (let
      (
        (transfer-data (unwrap! (map-get? transfer-requests transfer-id) ERR-TRANSFER-NOT-FOUND))
        (product-id (get product-id transfer-data))
        (current-owner (get current-owner transfer-data))
        (new-owner (get new-owner transfer-data))
        (transfer-location (get transfer-location transfer-data))
        (logistics-provider (get logistics-provider transfer-data))
      )
      (asserts! (or (is-eq tx-sender current-owner) 
                    (is-eq tx-sender new-owner)
                    (match logistics-provider provider (is-eq tx-sender provider) false)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get status transfer-data) TRANSFER-APPROVED) ERR-TRANSFER-NOT-APPROVED)
      
      (let
        (
          (ownership-data (unwrap! (map-get? product-ownership product-id) ERR-PRODUCT-NOT-FOUND))
          (current-location (get location ownership-data))
        )
        ;; Record custody change
        (unwrap-panic (record-custody-change 
          product-id 
          transfer-id 
          current-owner 
          new-owner 
          current-location 
          transfer-location 
          logistics-provider))
        
        ;; Update ownership
        (map-set product-ownership product-id {
          current-owner: new-owner,
          previous-owner: (some current-owner),
          ownership-since: block-height,
          role: (get role ownership-data), ;; Keep same role for now
          location: transfer-location,
          custody-chain-length: (+ (get custody-chain-length ownership-data) u1)
        })
        
        ;; Mark transfer as completed
        (map-set transfer-requests transfer-id (merge transfer-data {
          status: TRANSFER-COMPLETED,
          completed-at: (some block-height)
        }))
        
        ;; Update counters
        (var-set completed-transfers (+ (var-get completed-transfers) u1))
        
        (print {
          action: "transfer-completed",
          transfer-id: transfer-id,
          product-id: product-id,
          from: current-owner,
          to: new-owner,
          location: transfer-location,
          completed-by: tx-sender
        })
        (ok true)
      )
    )
  )
)

;; Cancel transfer (by current owner)
(define-public (cancel-transfer (transfer-id uint) (reason (string-ascii 200)))
  (begin
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    
    (let
      (
        (transfer-data (unwrap! (map-get? transfer-requests transfer-id) ERR-TRANSFER-NOT-FOUND))
      )
      (asserts! (is-eq (get current-owner transfer-data) tx-sender) ERR-UNAUTHORIZED)
      (asserts! (not (is-eq (get status transfer-data) TRANSFER-COMPLETED)) ERR-TRANSFER-ALREADY-COMPLETED)
      
      ;; Update transfer status
      (map-set transfer-requests transfer-id (merge transfer-data {
        status: TRANSFER-CANCELLED
      }))
      
      (print {
        action: "transfer-cancelled",
        transfer-id: transfer-id,
        cancelled-by: tx-sender,
        reason: reason
      })
      (ok true)
    )
  )
)

;; Set product transfer conditions
(define-public (set-product-conditions
  (product-id uint)
  (requires-cold-chain bool)
  (requires-signature bool)
  (requires-inspection bool)
  (max-transit-time uint)
  (special-handling (string-ascii 200))
)
  (begin
    (asserts! (is-current-owner product-id tx-sender) ERR-NOT-CURRENT-OWNER)
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    
    (map-set product-conditions product-id {
      requires-cold-chain: requires-cold-chain,
      requires-signature: requires-signature,
      requires-inspection: requires-inspection,
      max-transit-time: max-transit-time,
      special-handling: special-handling
    })
    
    (print {
      action: "conditions-set",
      product-id: product-id,
      set-by: tx-sender
    })
    (ok true)
  )
)

;; Administrative Functions
(define-public (add-authorized-logistics (provider principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set authorized-logistics provider true)
    (print {action: "logistics-authorized", provider: provider})
    (ok true)
  )
)

(define-public (remove-authorized-logistics (provider principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-delete authorized-logistics provider)
    (print {action: "logistics-removed", provider: provider})
    (ok true)
  )
)

(define-public (set-transfer-timeout (new-timeout uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set default-transfer-timeout new-timeout)
    (print {action: "timeout-updated", new-timeout: new-timeout})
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
(define-read-only (get-current-owner (product-id uint))
  (match (map-get? product-ownership product-id)
    ownership-data (ok (get current-owner ownership-data))
    (err ERR-PRODUCT-NOT-FOUND)
  )
)

(define-read-only (get-ownership-info (product-id uint))
  (map-get? product-ownership product-id)
)

(define-read-only (get-transfer-info (transfer-id uint))
  (map-get? transfer-requests transfer-id)
)

(define-read-only (get-transfer-history (product-id uint))
  ;; Returns basic info - frontend would need to query custody-history map for full details
  (match (map-get? product-ownership product-id)
    ownership-data (ok {
      current-owner: (get current-owner ownership-data),
      previous-owner: (get previous-owner ownership-data),
      custody-chain-length: (get custody-chain-length ownership-data),
      current-location: (get location ownership-data)
    })
    (err ERR-PRODUCT-NOT-FOUND)
  )
)

(define-read-only (get-custody-record (product-id uint) (sequence uint))
  (map-get? custody-history {product-id: product-id, sequence: sequence})
)

(define-read-only (get-stakeholder-info (stakeholder principal))
  (map-get? stakeholder-roles stakeholder)
)

(define-read-only (get-product-conditions (product-id uint))
  (map-get? product-conditions product-id)
)

(define-read-only (get-transfer-approval (transfer-id uint) (approver principal))
  (map-get? transfer-approvals {transfer-id: transfer-id, approver: approver})
)

(define-read-only (is-transfer-expired (transfer-id uint))
  (transfer-expired transfer-id)
)

(define-read-only (get-contract-stats)
  {
    total-transfers: (var-get total-transfers),
    completed-transfers: (var-get completed-transfers),
    next-transfer-id: (var-get next-transfer-id),
    default-timeout: (var-get default-transfer-timeout),
    contract-paused: (var-get contract-paused)
  }
)

(define-read-only (is-logistics-authorized (provider principal))
  (default-to false (map-get? authorized-logistics provider))
)


;; title: ownership-transfer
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

