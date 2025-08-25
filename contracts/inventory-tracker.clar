;; Inventory Tracker Contract
;; Manages real-time inventory levels and movements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INSUFFICIENT-STOCK (err u201))
(define-constant ERR-INVALID-QUANTITY (err u202))
(define-constant ERR-LOCATION-NOT-FOUND (err u203))

;; Data Variables
(define-data-var next-location-id uint u1)
(define-data-var next-movement-id uint u1)

;; Data Maps
(define-map locations
  { location-id: uint }
  {
    name: (string-ascii 100),
    address: (string-ascii 200),
    manager: principal,
    is-active: bool
  }
)

(define-map inventory
  { part-id: uint, location-id: uint }
  {
    current-stock: uint,
    reserved-stock: uint,
    reorder-point: uint,
    max-stock: uint,
    last-updated: uint
  }
)

(define-map stock-movements
  { movement-id: uint }
  {
    part-id: uint,
    location-id: uint,
    movement-type: (string-ascii 20),
    quantity: uint,
    reference: (string-ascii 100),
    timestamp: uint,
    operator: principal
  }
)

;; Public Functions

;; Register a new location
(define-public (register-location
  (name (string-ascii 100))
  (address (string-ascii 200))
  (manager principal))
  (let ((location-id (var-get next-location-id)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set locations
      { location-id: location-id }
      {
        name: name,
        address: address,
        manager: manager,
        is-active: true
      }
    )

    (var-set next-location-id (+ location-id u1))
    (ok location-id)
  )
)

;; Initialize inventory for a part at a location
(define-public (initialize-inventory
  (part-id uint)
  (location-id uint)
  (initial-stock uint)
  (reorder-point uint)
  (max-stock uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? locations { location-id: location-id })) ERR-LOCATION-NOT-FOUND)

    (map-set inventory
      { part-id: part-id, location-id: location-id }
      {
        current-stock: initial-stock,
        reserved-stock: u0,
        reorder-point: reorder-point,
        max-stock: max-stock,
        last-updated: block-height
      }
    )
    (ok true)
  )
)

;; Record stock movement (in/out)
(define-public (record-movement
  (part-id uint)
  (location-id uint)
  (movement-type (string-ascii 20))
  (quantity uint)
  (reference (string-ascii 100)))
  (let (
    (movement-id (var-get next-movement-id))
    (current-inventory (unwrap! (map-get? inventory { part-id: part-id, location-id: location-id }) ERR-LOCATION-NOT-FOUND))
    (current-stock (get current-stock current-inventory))
  )
    (asserts! (> quantity u0) ERR-INVALID-QUANTITY)

    ;; Check if it's an outbound movement and validate stock
    (if (is-eq movement-type "OUT")
      (asserts! (>= current-stock quantity) ERR-INSUFFICIENT-STOCK)
      true
    )

    ;; Record the movement
    (map-set stock-movements
      { movement-id: movement-id }
      {
        part-id: part-id,
        location-id: location-id,
        movement-type: movement-type,
        quantity: quantity,
        reference: reference,
        timestamp: block-height,
        operator: tx-sender
      }
    )

    ;; Update inventory levels
    (let ((new-stock
      (if (is-eq movement-type "IN")
        (+ current-stock quantity)
        (- current-stock quantity)
      )))
      (map-set inventory
        { part-id: part-id, location-id: location-id }
        (merge current-inventory {
          current-stock: new-stock,
          last-updated: block-height
        })
      )
    )

    (var-set next-movement-id (+ movement-id u1))
    (ok movement-id)
  )
)

;; Reserve stock for orders
(define-public (reserve-stock
  (part-id uint)
  (location-id uint)
  (quantity uint))
  (let ((current-inventory (unwrap! (map-get? inventory { part-id: part-id, location-id: location-id }) ERR-LOCATION-NOT-FOUND)))
    (let (
      (available-stock (- (get current-stock current-inventory) (get reserved-stock current-inventory)))
    )
      (asserts! (>= available-stock quantity) ERR-INSUFFICIENT-STOCK)

      (map-set inventory
        { part-id: part-id, location-id: location-id }
        (merge current-inventory {
          reserved-stock: (+ (get reserved-stock current-inventory) quantity),
          last-updated: block-height
        })
      )
      (ok true)
    )
  )
)

;; Read-only Functions

;; Get inventory for a part at a location
(define-read-only (get-inventory (part-id uint) (location-id uint))
  (map-get? inventory { part-id: part-id, location-id: location-id })
)

;; Get location details
(define-read-only (get-location (location-id uint))
  (map-get? locations { location-id: location-id })
)

;; Get stock movement details
(define-read-only (get-movement (movement-id uint))
  (map-get? stock-movements { movement-id: movement-id })
)

;; Check if reorder is needed
(define-read-only (needs-reorder (part-id uint) (location-id uint))
  (match (map-get? inventory { part-id: part-id, location-id: location-id })
    inventory-data
      (let ((available-stock (- (get current-stock inventory-data) (get reserved-stock inventory-data))))
        ;; replaced &lt;= with native Clarity <= operator
        (<= available-stock (get reorder-point inventory-data))
      )
    false
  )
)

;; Get available stock (current - reserved)
(define-read-only (get-available-stock (part-id uint) (location-id uint))
  (match (map-get? inventory { part-id: part-id, location-id: location-id })
    inventory-data
      (some (- (get current-stock inventory-data) (get reserved-stock inventory-data)))
    none
  )
)
