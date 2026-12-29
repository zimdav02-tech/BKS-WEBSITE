export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "17.1"
  }
  public: {
    Tables: {
      activity_events: {
        Row: {
          created_at: string
          description: string | null
          icon: string | null
          id: string
          title: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description?: string | null
          icon?: string | null
          id?: string
          title: string
          user_id: string
        }
        Update: {
          created_at?: string
          description?: string | null
          icon?: string | null
          id?: string
          title?: string
          user_id?: string
        }
        Relationships: []
      }
      airport_transfers: {
        Row: {
          airport: string | null
          arrival_at: string | null
          booking_id: string
          created_at: string
          driver_name: string | null
          driver_phone: string | null
          emergency_contact: string | null
          flight_number: string | null
          id: string
          ops_status: string
          pickup_location: string | null
          stage: Database["public"]["Enums"]["transfer_stage"]
          updated_at: string
          user_id: string | null
          vehicle_id: string | null
        }
        ComputedFields: never
        Insert: {
          airport?: string | null
          arrival_at?: string | null
          booking_id: string
          created_at?: string
          driver_name?: string | null
          driver_phone?: string | null
          emergency_contact?: string | null
          flight_number?: string | null
          id?: string
          ops_status?: string
          pickup_location?: string | null
          stage?: Database["public"]["Enums"]["transfer_stage"]
          updated_at?: string
          user_id?: string | null
          vehicle_id?: string | null
        }
        Update: {
          airport?: string | null
          arrival_at?: string | null
          booking_id?: string
          created_at?: string
          driver_name?: string | null
          driver_phone?: string | null
          emergency_contact?: string | null
          flight_number?: string | null
          id?: string
          ops_status?: string
          pickup_location?: string | null
          stage?: Database["public"]["Enums"]["transfer_stage"]
          updated_at?: string
          user_id?: string | null
          vehicle_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "airport_transfers_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "airport_transfers_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "staff_vehicle_catalogue"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "airport_transfers_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicle_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "airport_transfers_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicles"
            referencedColumns: ["id"]
          },
        ]
      }
      apartment_blackouts: {
        Row: {
          apartment_id: string
          created_at: string
          created_by: string | null
          end_date: string
          id: string
          reason: string | null
          start_date: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          apartment_id: string
          created_at?: string
          created_by?: string | null
          end_date: string
          id?: string
          reason?: string | null
          start_date: string
          updated_at?: string
        }
        Update: {
          apartment_id?: string
          created_at?: string
          created_by?: string | null
          end_date?: string
          id?: string
          reason?: string | null
          start_date?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "apartment_blackouts_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "apartment_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "apartment_blackouts_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "apartments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "apartment_blackouts_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "staff_apartment_catalogue"
            referencedColumns: ["id"]
          },
        ]
      }
      apartments: {
        Row: {
          address: string | null
          amenities: string[]
          bedrooms: number
          city: string | null
          created_at: string
          description: string | null
          hold_reason: string | null
          house_rules: string | null
          id: string
          images: string[]
          is_active: boolean
          map_url: string | null
          name: string
          nightly_rate: number
          unit_type: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          amenities?: string[]
          bedrooms?: number
          city?: string | null
          created_at?: string
          description?: string | null
          hold_reason?: string | null
          house_rules?: string | null
          id?: string
          images?: string[]
          is_active?: boolean
          map_url?: string | null
          name: string
          nightly_rate?: number
          unit_type?: string | null
          updated_at?: string
        }
        Update: {
          address?: string | null
          amenities?: string[]
          bedrooms?: number
          city?: string | null
          created_at?: string
          description?: string | null
          hold_reason?: string | null
          house_rules?: string | null
          id?: string
          images?: string[]
          is_active?: boolean
          map_url?: string | null
          name?: string
          nightly_rate?: number
          unit_type?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      audit_logs: {
        Row: {
          action: string
          actor_email: string | null
          actor_id: string | null
          created_at: string
          details: NonNullable<Json>
          entity_id: string | null
          entity_type: string | null
          id: string
          ip_address: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_email?: string | null
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          entity_id?: string | null
          entity_type?: string | null
          id?: string
          ip_address?: string | null
        }
        Update: {
          action?: string
          actor_email?: string | null
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          entity_id?: string | null
          entity_type?: string | null
          id?: string
          ip_address?: string | null
        }
        Relationships: []
      }
      booking_notes: {
        Row: {
          author_id: string
          body: string
          booking_id: string
          created_at: string
          id: string
        }
        ComputedFields: never
        Insert: {
          author_id: string
          body: string
          booking_id: string
          created_at?: string
          id?: string
        }
        Update: {
          author_id?: string
          body?: string
          booking_id?: string
          created_at?: string
          id?: string
        }
        Relationships: [
          {
            foreignKeyName: "booking_notes_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
        ]
      }
      booking_services: {
        Row: {
          amount: number
          apartment_id: string | null
          booking_id: string
          created_at: string
          details: NonNullable<Json>
          end_at: string | null
          id: string
          kind: Database["public"]["Enums"]["service_kind"]
          label: string
          start_at: string | null
          updated_at: string
          vehicle_id: string | null
        }
        ComputedFields: never
        Insert: {
          amount?: number
          apartment_id?: string | null
          booking_id: string
          created_at?: string
          details?: NonNullable<Json>
          end_at?: string | null
          id?: string
          kind: Database["public"]["Enums"]["service_kind"]
          label: string
          start_at?: string | null
          updated_at?: string
          vehicle_id?: string | null
        }
        Update: {
          amount?: number
          apartment_id?: string | null
          booking_id?: string
          created_at?: string
          details?: NonNullable<Json>
          end_at?: string | null
          id?: string
          kind?: Database["public"]["Enums"]["service_kind"]
          label?: string
          start_at?: string | null
          updated_at?: string
          vehicle_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "booking_services_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "apartment_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "apartments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_apartment_id_fkey"
            columns: ["apartment_id"]
            isOneToOne: false
            referencedRelation: "staff_apartment_catalogue"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "staff_vehicle_catalogue"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicle_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "booking_services_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicles"
            referencedColumns: ["id"]
          },
        ]
      }
      bookings: {
        Row: {
          created_at: string
          currency: string
          end_date: string | null
          id: string
          notes: string | null
          reference: string
          stage: Database["public"]["Enums"]["booking_stage"]
          start_date: string | null
          status: Database["public"]["Enums"]["booking_status"]
          title: string | null
          total_amount: number
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          currency?: string
          end_date?: string | null
          id?: string
          notes?: string | null
          reference?: string
          stage?: Database["public"]["Enums"]["booking_stage"]
          start_date?: string | null
          status?: Database["public"]["Enums"]["booking_status"]
          title?: string | null
          total_amount?: number
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          created_at?: string
          currency?: string
          end_date?: string | null
          id?: string
          notes?: string | null
          reference?: string
          stage?: Database["public"]["Enums"]["booking_stage"]
          start_date?: string | null
          status?: Database["public"]["Enums"]["booking_status"]
          title?: string | null
          total_amount?: number
          updated_at?: string
          user_id?: string | null
        }
        Relationships: []
      }
      cargo_orders: {
        Row: {
          booking_id: string | null
          category: string
          client_request_id: string | null
          collection_address: string
          collection_at: string | null
          collection_contact: string | null
          collection_phone: string | null
          created_at: string
          created_by: string | null
          currency: string
          delivery_address: string
          delivery_contact: string | null
          delivery_due_at: string | null
          delivery_phone: string | null
          description: string
          estimated_amount: number
          handling_notes: string | null
          height_cm: number | null
          id: string
          length_cm: number | null
          packages: number
          reference: string
          service_request_id: string | null
          status: string
          updated_at: string
          user_id: string | null
          weight_kg: number | null
          width_cm: number | null
        }
        ComputedFields: never
        Insert: {
          booking_id?: string | null
          category: string
          client_request_id?: string | null
          collection_address: string
          collection_at?: string | null
          collection_contact?: string | null
          collection_phone?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          delivery_address: string
          delivery_contact?: string | null
          delivery_due_at?: string | null
          delivery_phone?: string | null
          description: string
          estimated_amount?: number
          handling_notes?: string | null
          height_cm?: number | null
          id?: string
          length_cm?: number | null
          packages: number
          reference?: string
          service_request_id?: string | null
          status?: string
          updated_at?: string
          user_id?: string | null
          weight_kg?: number | null
          width_cm?: number | null
        }
        Update: {
          booking_id?: string | null
          category?: string
          client_request_id?: string | null
          collection_address?: string
          collection_at?: string | null
          collection_contact?: string | null
          collection_phone?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          delivery_address?: string
          delivery_contact?: string | null
          delivery_due_at?: string | null
          delivery_phone?: string | null
          description?: string
          estimated_amount?: number
          handling_notes?: string | null
          height_cm?: number | null
          id?: string
          length_cm?: number | null
          packages?: number
          reference?: string
          service_request_id?: string | null
          status?: string
          updated_at?: string
          user_id?: string | null
          weight_kg?: number | null
          width_cm?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "cargo_orders_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cargo_orders_service_request_id_fkey"
            columns: ["service_request_id"]
            isOneToOne: false
            referencedRelation: "service_requests"
            referencedColumns: ["id"]
          },
        ]
      }
      cargo_shipments: {
        Row: {
          cargo_order_id: string
          collected_at: string | null
          created_at: string
          created_by: string | null
          delivered_at: string | null
          delivery_notes: string | null
          driver_id: string | null
          failure_reason: string | null
          id: string
          reference: string
          status: string
          updated_at: string
          vehicle_id: string | null
        }
        ComputedFields: never
        Insert: {
          cargo_order_id: string
          collected_at?: string | null
          created_at?: string
          created_by?: string | null
          delivered_at?: string | null
          delivery_notes?: string | null
          driver_id?: string | null
          failure_reason?: string | null
          id?: string
          reference?: string
          status?: string
          updated_at?: string
          vehicle_id?: string | null
        }
        Update: {
          cargo_order_id?: string
          collected_at?: string | null
          created_at?: string
          created_by?: string | null
          delivered_at?: string | null
          delivery_notes?: string | null
          driver_id?: string | null
          failure_reason?: string | null
          id?: string
          reference?: string
          status?: string
          updated_at?: string
          vehicle_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "cargo_shipments_cargo_order_id_fkey"
            columns: ["cargo_order_id"]
            isOneToOne: true
            referencedRelation: "cargo_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cargo_shipments_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "staff_vehicle_catalogue"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cargo_shipments_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicle_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cargo_shipments_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicles"
            referencedColumns: ["id"]
          },
        ]
      }
      cargo_tracking_events: {
        Row: {
          actor_id: string | null
          created_at: string
          id: string
          note: string | null
          shipment_id: string
          status: string
        }
        ComputedFields: never
        Insert: {
          actor_id?: string | null
          created_at?: string
          id?: string
          note?: string | null
          shipment_id: string
          status: string
        }
        Update: {
          actor_id?: string | null
          created_at?: string
          id?: string
          note?: string | null
          shipment_id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "cargo_tracking_events_shipment_id_fkey"
            columns: ["shipment_id"]
            isOneToOne: false
            referencedRelation: "cargo_shipments"
            referencedColumns: ["id"]
          },
        ]
      }
      conversations: {
        Row: {
          assigned_to: string | null
          booking_id: string | null
          cargo_order_id: string | null
          category: string
          client_request_id: string | null
          created_at: string
          department: Database["public"]["Enums"]["staff_department"] | null
          due_at: string | null
          id: string
          last_message_at: string
          priority: string
          reference: string
          resolution_note: string | null
          subject: string
          support_status: string
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          assigned_to?: string | null
          booking_id?: string | null
          cargo_order_id?: string | null
          category?: string
          client_request_id?: string | null
          created_at?: string
          department?: Database["public"]["Enums"]["staff_department"] | null
          due_at?: string | null
          id?: string
          last_message_at?: string
          priority?: string
          reference?: string
          resolution_note?: string | null
          subject?: string
          support_status?: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          assigned_to?: string | null
          booking_id?: string | null
          cargo_order_id?: string | null
          category?: string
          client_request_id?: string | null
          created_at?: string
          department?: Database["public"]["Enums"]["staff_department"] | null
          due_at?: string | null
          id?: string
          last_message_at?: string
          priority?: string
          reference?: string
          resolution_note?: string | null
          subject?: string
          support_status?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "conversations_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "conversations_cargo_order_id_fkey"
            columns: ["cargo_order_id"]
            isOneToOne: false
            referencedRelation: "cargo_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      department_details: {
        Row: {
          department: Database["public"]["Enums"]["staff_department"]
          label: string
          summary: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          department: Database["public"]["Enums"]["staff_department"]
          label: string
          summary?: string | null
          updated_at?: string
        }
        Update: {
          department?: Database["public"]["Enums"]["staff_department"]
          label?: string
          summary?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      disposable_email_domains: {
        Row: {
          created_at: string
          domain: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          domain: string
        }
        Update: {
          created_at?: string
          domain?: string
        }
        Relationships: []
      }
      documents: {
        Row: {
          category: Database["public"]["Enums"]["document_category"]
          created_at: string
          id: string
          mime_type: string | null
          name: string
          size_bytes: number | null
          storage_path: string
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          category?: Database["public"]["Enums"]["document_category"]
          created_at?: string
          id?: string
          mime_type?: string | null
          name: string
          size_bytes?: number | null
          storage_path: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          category?: Database["public"]["Enums"]["document_category"]
          created_at?: string
          id?: string
          mime_type?: string | null
          name?: string
          size_bytes?: number | null
          storage_path?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: []
      }
      employee_profiles: {
        Row: {
          application_note: string | null
          created_at: string
          decision_reason: string | null
          department: Database["public"]["Enums"]["staff_department"] | null
          employee_ref: string
          employment_status: string
          job_title: string | null
          requested_role: Database["public"]["Enums"]["app_role"] | null
          reviewed_at: string | null
          reviewed_by: string | null
          staff_note: string | null
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          application_note?: string | null
          created_at?: string
          decision_reason?: string | null
          department?: Database["public"]["Enums"]["staff_department"] | null
          employee_ref: string
          employment_status?: string
          job_title?: string | null
          requested_role?: Database["public"]["Enums"]["app_role"] | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          staff_note?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          application_note?: string | null
          created_at?: string
          decision_reason?: string | null
          department?: Database["public"]["Enums"]["staff_department"] | null
          employee_ref?: string
          employment_status?: string
          job_title?: string | null
          requested_role?: Database["public"]["Enums"]["app_role"] | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          staff_note?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      finance_audit_logs: {
        Row: {
          action: string
          actor_email: string | null
          actor_id: string | null
          created_at: string
          details: NonNullable<Json>
          entity_id: string | null
          entity_type: string | null
          id: string
          new_status: string | null
          previous_status: string | null
          transaction_reference: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_email?: string | null
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          entity_id?: string | null
          entity_type?: string | null
          id?: string
          new_status?: string | null
          previous_status?: string | null
          transaction_reference?: string | null
        }
        Update: {
          action?: string
          actor_email?: string | null
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          entity_id?: string | null
          entity_type?: string | null
          id?: string
          new_status?: string | null
          previous_status?: string | null
          transaction_reference?: string | null
        }
        Relationships: []
      }
      finance_bank_accounts: {
        Row: {
          account_name: string
          account_number: string
          bank_name: string
          branch: string | null
          created_at: string
          created_by: string | null
          currency: string
          id: string
          low_balance_threshold: number
          notes: string | null
          opening_balance: number
          status: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          account_name: string
          account_number: string
          bank_name: string
          branch?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          id?: string
          low_balance_threshold?: number
          notes?: string | null
          opening_balance?: number
          status?: string
          updated_at?: string
        }
        Update: {
          account_name?: string
          account_number?: string
          bank_name?: string
          branch?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          id?: string
          low_balance_threshold?: number
          notes?: string | null
          opening_balance?: number
          status?: string
          updated_at?: string
        }
        Relationships: []
      }
      finance_bank_integrations: {
        Row: {
          bank_account_id: string | null
          created_at: string
          id: string
          integration_kind: string
          last_tested_at: string | null
          notes: string | null
          provider_name: string
          status: string
          updated_at: string
          webhook_path: string | null
        }
        ComputedFields: never
        Insert: {
          bank_account_id?: string | null
          created_at?: string
          id?: string
          integration_kind: string
          last_tested_at?: string | null
          notes?: string | null
          provider_name: string
          status?: string
          updated_at?: string
          webhook_path?: string | null
        }
        Update: {
          bank_account_id?: string | null
          created_at?: string
          id?: string
          integration_kind?: string
          last_tested_at?: string | null
          notes?: string | null
          provider_name?: string
          status?: string
          updated_at?: string
          webhook_path?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "finance_bank_integrations_bank_account_id_fkey"
            columns: ["bank_account_id"]
            isOneToOne: false
            referencedRelation: "finance_bank_accounts"
            referencedColumns: ["id"]
          },
        ]
      }
      finance_portal_accounts: {
        Row: {
          created_at: string
          must_change_password: boolean
          password_changed_at: string | null
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          must_change_password?: boolean
          password_changed_at?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          must_change_password?: boolean
          password_changed_at?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      finance_reconciliations: {
        Row: {
          created_at: string
          id: string
          matched_by: string | null
          payment_id: string
          transaction_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          matched_by?: string | null
          payment_id: string
          transaction_id: string
        }
        Update: {
          created_at?: string
          id?: string
          matched_by?: string | null
          payment_id?: string
          transaction_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "finance_reconciliations_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: true
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "finance_reconciliations_transaction_id_fkey"
            columns: ["transaction_id"]
            isOneToOne: true
            referencedRelation: "finance_transactions"
            referencedColumns: ["id"]
          },
        ]
      }
      designated_finance_seed: {
        Row: {
          activated_at: string | null
          created_at: string
          email: string
          password_claimed_at: string | null
          profile_id: string
          updated_at: string
        }
        Insert: {
          activated_at?: string | null
          created_at?: string
          email: string
          password_claimed_at?: string | null
          profile_id: string
          updated_at?: string
        }
        Update: {
          activated_at?: string | null
          created_at?: string
          email?: string
          password_claimed_at?: string | null
          profile_id?: string
          updated_at?: string
        }
        Relationships: []
      }
      finance_settings: {
        Row: {
          default_low_balance: number
          high_value_reversal_amount: number
          id: boolean
          unusual_amount_multiplier: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          default_low_balance?: number
          high_value_reversal_amount?: number
          id?: boolean
          unusual_amount_multiplier?: number
          updated_at?: string
        }
        Update: {
          default_low_balance?: number
          high_value_reversal_amount?: number
          id?: boolean
          unusual_amount_multiplier?: number
          updated_at?: string
        }
        Relationships: []
      }
      finance_statement_imports: {
        Row: {
          bank_account_id: string
          created_at: string
          filename: string | null
          id: string
          imported_by: string | null
          row_count: number
        }
        ComputedFields: never
        Insert: {
          bank_account_id: string
          created_at?: string
          filename?: string | null
          id?: string
          imported_by?: string | null
          row_count?: number
        }
        Update: {
          bank_account_id?: string
          created_at?: string
          filename?: string | null
          id?: string
          imported_by?: string | null
          row_count?: number
        }
        Relationships: [
          {
            foreignKeyName: "finance_statement_imports_bank_account_id_fkey"
            columns: ["bank_account_id"]
            isOneToOne: false
            referencedRelation: "finance_bank_accounts"
            referencedColumns: ["id"]
          },
        ]
      }
      finance_transaction_events: {
        Row: {
          action: string
          actor_id: string | null
          created_at: string
          details: NonNullable<Json>
          id: string
          new_status: string | null
          previous_status: string | null
          transaction_id: string
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          new_status?: string | null
          previous_status?: string | null
          transaction_id: string
        }
        Update: {
          action?: string
          actor_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          new_status?: string | null
          previous_status?: string | null
          transaction_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "finance_transaction_events_transaction_id_fkey"
            columns: ["transaction_id"]
            isOneToOne: false
            referencedRelation: "finance_transactions"
            referencedColumns: ["id"]
          },
        ]
      }
      finance_transactions: {
        Row: {
          amount: number
          bank_account_id: string
          bank_reference: string | null
          booking_id: string | null
          confirmed_at: string | null
          confirmed_by: string | null
          counterparty: string | null
          created_at: string
          created_by: string | null
          currency: string
          description: string
          direction: string
          division: string | null
          evidence_note: string | null
          evidence_source: string | null
          id: string
          import_id: string | null
          occurred_at: string
          original_transaction_id: string | null
          payment_id: string | null
          reference: string
          rejection_reason: string | null
          reversal_authorised_by: string | null
          reversal_reason: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: string
          supporting_document_path: string | null
          updated_at: string
          finance_has_bank_evidence: boolean | null
          finance_transaction_json: Json | null
        }
        ComputedFields: "finance_has_bank_evidence" | "finance_transaction_json"
        Insert: {
          amount: number
          bank_account_id: string
          bank_reference?: string | null
          booking_id?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          counterparty?: string | null
          created_at?: string
          created_by?: string | null
          currency: string
          description: string
          direction: string
          division?: string | null
          evidence_note?: string | null
          evidence_source?: string | null
          id?: string
          import_id?: string | null
          occurred_at: string
          original_transaction_id?: string | null
          payment_id?: string | null
          reference: string
          rejection_reason?: string | null
          reversal_authorised_by?: string | null
          reversal_reason?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          supporting_document_path?: string | null
          updated_at?: string
        }
        Update: {
          amount?: number
          bank_account_id?: string
          bank_reference?: string | null
          booking_id?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          counterparty?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          description?: string
          direction?: string
          division?: string | null
          evidence_note?: string | null
          evidence_source?: string | null
          id?: string
          import_id?: string | null
          occurred_at?: string
          original_transaction_id?: string | null
          payment_id?: string | null
          reference?: string
          rejection_reason?: string | null
          reversal_authorised_by?: string | null
          reversal_reason?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          supporting_document_path?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "finance_transactions_bank_account_id_fkey"
            columns: ["bank_account_id"]
            isOneToOne: false
            referencedRelation: "finance_bank_accounts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "finance_transactions_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "finance_transactions_import_id_fkey"
            columns: ["import_id"]
            isOneToOne: false
            referencedRelation: "finance_statement_imports"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "finance_transactions_original_transaction_id_fkey"
            columns: ["original_transaction_id"]
            isOneToOne: false
            referencedRelation: "finance_transactions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "finance_transactions_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
        ]
      }
      messages: {
        Row: {
          attachment_name: string | null
          attachment_path: string | null
          body: string | null
          conversation_id: string
          created_at: string
          id: string
          is_internal: boolean
          read_at: string | null
          sender_id: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          attachment_name?: string | null
          attachment_path?: string | null
          body?: string | null
          conversation_id: string
          created_at?: string
          id?: string
          is_internal?: boolean
          read_at?: string | null
          sender_id?: string | null
          updated_at?: string
        }
        Update: {
          attachment_name?: string | null
          attachment_path?: string | null
          body?: string | null
          conversation_id?: string
          created_at?: string
          id?: string
          is_internal?: boolean
          read_at?: string | null
          sender_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "messages_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversations"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_preferences: {
        Row: {
          category: string
          enabled: boolean
          user_id: string
        }
        ComputedFields: never
        Insert: {
          category: string
          enabled?: boolean
          user_id: string
        }
        Update: {
          category?: string
          enabled?: boolean
          user_id?: string
        }
        Relationships: []
      }
      notifications: {
        Row: {
          action_url: string | null
          category: string
          created_at: string
          created_by: string | null
          description: string | null
          event_key: string | null
          expires_at: string | null
          id: string
          is_read: boolean
          kind: string
          priority: string
          reference: string | null
          title: string
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          action_url?: string | null
          category?: string
          created_at?: string
          created_by?: string | null
          description?: string | null
          event_key?: string | null
          expires_at?: string | null
          id?: string
          is_read?: boolean
          kind?: string
          priority?: string
          reference?: string | null
          title: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          action_url?: string | null
          category?: string
          created_at?: string
          created_by?: string | null
          description?: string | null
          event_key?: string | null
          expires_at?: string | null
          id?: string
          is_read?: boolean
          kind?: string
          priority?: string
          reference?: string | null
          title?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: []
      }
      payments: {
        Row: {
          amount: number
          booking_id: string | null
          created_at: string
          currency: string
          id: string
          invoice_url: string | null
          method: string | null
          proof_path: string | null
          receipt_url: string | null
          reference: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          status: Database["public"]["Enums"]["payment_status"]
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          amount?: number
          booking_id?: string | null
          created_at?: string
          currency?: string
          id?: string
          invoice_url?: string | null
          method?: string | null
          proof_path?: string | null
          receipt_url?: string | null
          reference?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["payment_status"]
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          amount?: number
          booking_id?: string | null
          created_at?: string
          currency?: string
          id?: string
          invoice_url?: string | null
          method?: string | null
          proof_path?: string | null
          receipt_url?: string | null
          reference?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: Database["public"]["Enums"]["payment_status"]
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "payments_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_url: string | null
          created_at: string
          email: string
          full_name: string | null
          id: string
          is_verified: boolean
          phone: string | null
          status: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          avatar_url?: string | null
          created_at?: string
          email: string
          full_name?: string | null
          id: string
          is_verified?: boolean
          phone?: string | null
          status?: string
          updated_at?: string
        }
        Update: {
          avatar_url?: string | null
          created_at?: string
          email?: string
          full_name?: string | null
          id?: string
          is_verified?: boolean
          phone?: string | null
          status?: string
          updated_at?: string
        }
        Relationships: []
      }
      registration_tickets: {
        Row: {
          created_at: string
          email: string
          expires_at: string
          id: string
          ip_address: string | null
          token_hash: string
          used_at: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          email: string
          expires_at: string
          id?: string
          ip_address?: string | null
          token_hash: string
          used_at?: string | null
        }
        Update: {
          created_at?: string
          email?: string
          expires_at?: string
          id?: string
          ip_address?: string | null
          token_hash?: string
          used_at?: string | null
        }
        Relationships: []
      }
      reviews: {
        Row: {
          booking_id: string | null
          comment: string | null
          created_at: string
          id: string
          rating: number
          subject: string
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          booking_id?: string | null
          comment?: string | null
          created_at?: string
          id?: string
          rating: number
          subject: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          booking_id?: string | null
          comment?: string | null
          created_at?: string
          id?: string
          rating?: number
          subject?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "reviews_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
        ]
      }
      saved_services: {
        Row: {
          created_at: string
          href: string | null
          id: string
          image_url: string | null
          item_id: string | null
          kind: Database["public"]["Enums"]["service_kind"]
          label: string
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          href?: string | null
          id?: string
          image_url?: string | null
          item_id?: string | null
          kind: Database["public"]["Enums"]["service_kind"]
          label: string
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          href?: string | null
          id?: string
          image_url?: string | null
          item_id?: string | null
          kind?: Database["public"]["Enums"]["service_kind"]
          label?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      security_events: {
        Row: {
          account_id: string | null
          created_at: string
          details: NonNullable<Json>
          email: string | null
          event_type: string
          id: string
          ip_address: string | null
          reason: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: string
        }
        ComputedFields: never
        Insert: {
          account_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          email?: string | null
          event_type: string
          id?: string
          ip_address?: string | null
          reason: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
        }
        Update: {
          account_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          email?: string | null
          event_type?: string
          id?: string
          ip_address?: string | null
          reason?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
        }
        Relationships: []
      }
      security_rate_buckets: {
        Row: {
          attempt_count: number
          bucket_key: string
          cooldown_until: string | null
          window_started_at: string
        }
        ComputedFields: never
        Insert: {
          attempt_count?: number
          bucket_key: string
          cooldown_until?: string | null
          window_started_at?: string
        }
        Update: {
          attempt_count?: number
          bucket_key?: string
          cooldown_until?: string | null
          window_started_at?: string
        }
        Relationships: []
      }
      security_settings: {
        Row: {
          admin_login_limit: number
          admin_mfa_required: boolean
          captcha_enabled: boolean
          disposable_email_block: boolean
          email_verification_required: boolean
          id: boolean
          login_cooldown_minutes: number
          login_ip_limit: number
          login_limit: number
          login_window_minutes: number
          registration_limit: number
          registration_window_minutes: number
          suspicious_detection: boolean
          updated_at: string
          updated_by: string | null
          verification_request_limit: number
        }
        ComputedFields: never
        Insert: {
          admin_login_limit?: number
          admin_mfa_required?: boolean
          captcha_enabled?: boolean
          disposable_email_block?: boolean
          email_verification_required?: boolean
          id?: boolean
          login_cooldown_minutes?: number
          login_ip_limit?: number
          login_limit?: number
          login_window_minutes?: number
          registration_limit?: number
          registration_window_minutes?: number
          suspicious_detection?: boolean
          updated_at?: string
          updated_by?: string | null
          verification_request_limit?: number
        }
        Update: {
          admin_login_limit?: number
          admin_mfa_required?: boolean
          captcha_enabled?: boolean
          disposable_email_block?: boolean
          email_verification_required?: boolean
          id?: boolean
          login_cooldown_minutes?: number
          login_ip_limit?: number
          login_limit?: number
          login_window_minutes?: number
          registration_limit?: number
          registration_window_minutes?: number
          suspicious_detection?: boolean
          updated_at?: string
          updated_by?: string | null
          verification_request_limit?: number
        }
        Relationships: []
      }
      service_requests: {
        Row: {
          assigned_to: string | null
          budget: number | null
          contact_email: string | null
          contact_name: string | null
          contact_phone: string | null
          created_at: string
          details: NonNullable<Json>
          id: string
          message: string | null
          preferred_date: string | null
          reference: string
          staff_notes: string | null
          status: Database["public"]["Enums"]["request_status"]
          subject: string
          type: Database["public"]["Enums"]["request_type"]
          updated_at: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          assigned_to?: string | null
          budget?: number | null
          contact_email?: string | null
          contact_name?: string | null
          contact_phone?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          message?: string | null
          preferred_date?: string | null
          reference?: string
          staff_notes?: string | null
          status?: Database["public"]["Enums"]["request_status"]
          subject: string
          type?: Database["public"]["Enums"]["request_type"]
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          assigned_to?: string | null
          budget?: number | null
          contact_email?: string | null
          contact_name?: string | null
          contact_phone?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          message?: string | null
          preferred_date?: string | null
          reference?: string
          staff_notes?: string | null
          status?: Database["public"]["Enums"]["request_status"]
          subject?: string
          type?: Database["public"]["Enums"]["request_type"]
          updated_at?: string
          user_id?: string | null
        }
        Relationships: []
      }
      user_roles: {
        Row: {
          created_at: string
          id: string
          role: Database["public"]["Enums"]["app_role"]
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          role: Database["public"]["Enums"]["app_role"]
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          role?: Database["public"]["Enums"]["app_role"]
          user_id?: string
        }
        Relationships: []
      }
      vehicle_maintenance: {
        Row: {
          cost: number | null
          created_at: string
          currency: string
          id: string
          maintenance_type: string
          mileage: number | null
          next_service_on: string | null
          notes: string | null
          recorded_by: string | null
          serviced_on: string
          status: Database["public"]["Enums"]["maintenance_status"]
          updated_at: string
          vehicle_id: string
        }
        ComputedFields: never
        Insert: {
          cost?: number | null
          created_at?: string
          currency?: string
          id?: string
          maintenance_type: string
          mileage?: number | null
          next_service_on?: string | null
          notes?: string | null
          recorded_by?: string | null
          serviced_on?: string
          status?: Database["public"]["Enums"]["maintenance_status"]
          updated_at?: string
          vehicle_id: string
        }
        Update: {
          cost?: number | null
          created_at?: string
          currency?: string
          id?: string
          maintenance_type?: string
          mileage?: number | null
          next_service_on?: string | null
          notes?: string | null
          recorded_by?: string | null
          serviced_on?: string
          status?: Database["public"]["Enums"]["maintenance_status"]
          updated_at?: string
          vehicle_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "vehicle_maintenance_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "staff_vehicle_catalogue"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "vehicle_maintenance_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicle_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "vehicle_maintenance_vehicle_id_fkey"
            columns: ["vehicle_id"]
            isOneToOne: false
            referencedRelation: "vehicles"
            referencedColumns: ["id"]
          },
        ]
      }
      vehicles: {
        Row: {
          category: string | null
          created_at: string
          daily_rate: number
          fuel_policy: string | null
          fuel_type: string | null
          hourly_rate: number
          id: string
          images: string[]
          insurance_info: string | null
          is_active: boolean
          make: string | null
          mileage: number | null
          model: string | null
          name: string
          notes: string | null
          registration: string | null
          seats: number
          service_hold: Database["public"]["Enums"]["vehicle_status"] | null
          status: Database["public"]["Enums"]["vehicle_status"]
          transmission: string | null
          updated_at: string
          year: number | null
        }
        ComputedFields: never
        Insert: {
          category?: string | null
          created_at?: string
          daily_rate?: number
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number
          id?: string
          images?: string[]
          insurance_info?: string | null
          is_active?: boolean
          make?: string | null
          mileage?: number | null
          model?: string | null
          name: string
          notes?: string | null
          registration?: string | null
          seats?: number
          service_hold?: Database["public"]["Enums"]["vehicle_status"] | null
          status?: Database["public"]["Enums"]["vehicle_status"]
          transmission?: string | null
          updated_at?: string
          year?: number | null
        }
        Update: {
          category?: string | null
          created_at?: string
          daily_rate?: number
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number
          id?: string
          images?: string[]
          insurance_info?: string | null
          is_active?: boolean
          make?: string | null
          mileage?: number | null
          model?: string | null
          name?: string
          notes?: string | null
          registration?: string | null
          seats?: number
          service_hold?: Database["public"]["Enums"]["vehicle_status"] | null
          status?: Database["public"]["Enums"]["vehicle_status"]
          transmission?: string | null
          updated_at?: string
          year?: number | null
        }
        Relationships: []
      }
      work_assignments: {
        Row: {
          assignee_id: string
          booking_id: string
          booking_service_id: string | null
          created_at: string
          created_by: string | null
          id: string
          kind: string
          readiness: string
          transfer_id: string | null
        }
        ComputedFields: never
        Insert: {
          assignee_id: string
          booking_id: string
          booking_service_id?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          kind: string
          readiness?: string
          transfer_id?: string | null
        }
        Update: {
          assignee_id?: string
          booking_id?: string
          booking_service_id?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          kind?: string
          readiness?: string
          transfer_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "work_assignments_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_assignments_booking_service_id_fkey"
            columns: ["booking_service_id"]
            isOneToOne: false
            referencedRelation: "booking_services"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_assignments_transfer_id_fkey"
            columns: ["transfer_id"]
            isOneToOne: false
            referencedRelation: "airport_transfers"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      apartment_listings: {
        Row: {
          address: string | null
          amenities: string[] | null
          bedrooms: number | null
          city: string | null
          description: string | null
          house_rules: string | null
          id: string | null
          images: string[] | null
          is_active: boolean | null
          map_url: string | null
          name: string | null
          nightly_rate: number | null
          unit_type: string | null
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          amenities?: string[] | null
          bedrooms?: number | null
          city?: string | null
          description?: string | null
          house_rules?: string | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          map_url?: string | null
          name?: string | null
          nightly_rate?: number | null
          unit_type?: string | null
        }
        Update: {
          address?: string | null
          amenities?: string[] | null
          bedrooms?: number | null
          city?: string | null
          description?: string | null
          house_rules?: string | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          map_url?: string | null
          name?: string | null
          nightly_rate?: number | null
          unit_type?: string | null
        }
        Relationships: []
      }
      staff_apartment_catalogue: {
        Row: {
          address: string | null
          amenities: string[] | null
          bedrooms: number | null
          city: string | null
          created_at: string | null
          description: string | null
          hold_reason: string | null
          house_rules: string | null
          id: string | null
          images: string[] | null
          is_active: boolean | null
          map_url: string | null
          name: string | null
          nightly_rate: number | null
          unit_type: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          amenities?: string[] | null
          bedrooms?: number | null
          city?: string | null
          created_at?: string | null
          description?: string | null
          hold_reason?: string | null
          house_rules?: string | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          map_url?: string | null
          name?: string | null
          nightly_rate?: number | null
          unit_type?: string | null
          updated_at?: string | null
        }
        Update: {
          address?: string | null
          amenities?: string[] | null
          bedrooms?: number | null
          city?: string | null
          created_at?: string | null
          description?: string | null
          hold_reason?: string | null
          house_rules?: string | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          map_url?: string | null
          name?: string | null
          nightly_rate?: number | null
          unit_type?: string | null
          updated_at?: string | null
        }
        Relationships: []
      }
      staff_vehicle_catalogue: {
        Row: {
          category: string | null
          created_at: string | null
          daily_rate: number | null
          fuel_policy: string | null
          fuel_type: string | null
          hourly_rate: number | null
          id: string | null
          images: string[] | null
          is_active: boolean | null
          make: string | null
          model: string | null
          name: string | null
          registration: string | null
          seats: number | null
          service_hold: Database["public"]["Enums"]["vehicle_status"] | null
          status: Database["public"]["Enums"]["vehicle_status"] | null
          transmission: string | null
          updated_at: string | null
          year: number | null
        }
        ComputedFields: never
        Insert: {
          category?: string | null
          created_at?: string | null
          daily_rate?: number | null
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          make?: string | null
          model?: string | null
          name?: string | null
          registration?: string | null
          seats?: number | null
          service_hold?: Database["public"]["Enums"]["vehicle_status"] | null
          status?: Database["public"]["Enums"]["vehicle_status"] | null
          transmission?: string | null
          updated_at?: string | null
          year?: number | null
        }
        Update: {
          category?: string | null
          created_at?: string | null
          daily_rate?: number | null
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          make?: string | null
          model?: string | null
          name?: string | null
          registration?: string | null
          seats?: number | null
          service_hold?: Database["public"]["Enums"]["vehicle_status"] | null
          status?: Database["public"]["Enums"]["vehicle_status"] | null
          transmission?: string | null
          updated_at?: string | null
          year?: number | null
        }
        Relationships: []
      }
      vehicle_listings: {
        Row: {
          category: string | null
          daily_rate: number | null
          fuel_policy: string | null
          fuel_type: string | null
          hourly_rate: number | null
          id: string | null
          images: string[] | null
          is_active: boolean | null
          make: string | null
          model: string | null
          name: string | null
          registration: string | null
          seats: number | null
          status: Database["public"]["Enums"]["vehicle_status"] | null
          transmission: string | null
          year: number | null
        }
        ComputedFields: never
        Insert: {
          category?: string | null
          daily_rate?: number | null
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          make?: string | null
          model?: string | null
          name?: string | null
          registration?: string | null
          seats?: number | null
          status?: Database["public"]["Enums"]["vehicle_status"] | null
          transmission?: string | null
          year?: number | null
        }
        Update: {
          category?: string | null
          daily_rate?: number | null
          fuel_policy?: string | null
          fuel_type?: string | null
          hourly_rate?: number | null
          id?: string | null
          images?: string[] | null
          is_active?: boolean | null
          make?: string | null
          model?: string | null
          name?: string | null
          registration?: string | null
          seats?: number | null
          status?: Database["public"]["Enums"]["vehicle_status"] | null
          transmission?: string | null
          year?: number | null
        }
        Relationships: []
      }
    }
    Functions: {
      account_is_open: { Args: { _user_id: string }; Returns: boolean }
      add_disposable_email_domain: {
        Args: { _domain: string }
        Returns: undefined
      }
      admin_report: {
        Args: {
          _category?: string
          _department?: string
          _from?: string
          _row_limit?: number
          _section?: string
          _status?: string
          _to?: string
        }
        Returns: Json
      }
      anonymise_customer_account: {
        Args: { _customer_id: string; _reason: string }
        Returns: Json
      }
      apartment_busy_ranges: {
        Args: { _apartment_id: string }
        Returns: {
          end_at: string
          source: string
          start_at: string
        }[]
      }
      apartment_day_status: {
        Args: { on_date?: string }
        Returns: {
          apartment_id: string
          status: string
        }[]
      }
      apartment_image_visible: {
        Args: { _apartment_id: string }
        Returns: boolean
      }
      apply_vehicle_status: {
        Args: { _vehicle_id: string }
        Returns: undefined
      }
      assert_login_allowed: {
        Args: { _email: string; _ip: string }
        Returns: Json
      }
      assign_airport_transfer: {
        Args: { _driver_id: string; _transfer_id: string; _vehicle_id: string }
        Returns: Json
      }
      assign_cargo_shipment: {
        Args: { _driver_id: string; _shipment_id: string; _vehicle_id: string }
        Returns: Json
      }
      assign_work: {
        Args: {
          _assignee_id: string
          _booking_id: string
          _booking_service_id: string
          _kind: string
          _transfer_id: string
        }
        Returns: string
      }
      can_manage_apartments: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      can_manage_vehicles: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      can_read_apartment_records: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      cargo_actor_allowed: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      cargo_at: { Args: { _value: string }; Returns: string }
      cargo_catalogue_amount: { Args: { _booking_id: string }; Returns: number }
      cargo_order_transition_allowed: {
        Args: { _from: string; _to: string }
        Returns: boolean
      }
      cargo_shipment_transition_allowed: {
        Args: { _from: string; _to: string }
        Returns: boolean
      }
      catalogue_service_amount: {
        Args: {
          _apartment_id: string
          _end: string
          _kind: string
          _start: string
          _vehicle_id: string
        }
        Returns: Json
      }
      clear_rate_bucket: { Args: { _key: string }; Returns: undefined }
      compute_vehicle_status: {
        Args: { _vehicle_id: string }
        Returns: Database["public"]["Enums"]["vehicle_status"]
      }
      create_cargo_order: {
        Args: {
          _booking_id: string
          _category: string
          _collection_address: string
          _collection_at: string
          _collection_contact: string
          _collection_phone: string
          _customer_id: string
          _delivery_address: string
          _delivery_contact: string
          _delivery_due: string
          _delivery_phone: string
          _description: string
          _estimated_amount: number
          _handling: string
          _height_cm: number
          _length_cm: number
          _packages: number
          _request_id: string
          _service_request_id: string
          _weight: number
          _width_cm: number
        }
        Returns: Json
      }
      create_cargo_shipment: { Args: { _order_id: string }; Returns: Json }
      create_support_ticket: {
        Args: {
          _body: string
          _booking_id: string
          _cargo_order_id: string
          _category: string
          _customer_id: string
          _department: Database["public"]["Enums"]["staff_department"]
          _priority: string
          _request_id: string
          _subject: string
        }
        Returns: Json
      }
      current_security_settings: {
        Args: Record<PropertyKey, never>
        Returns: {
          admin_login_limit: number
          admin_mfa_required: boolean
          captcha_enabled: boolean
          disposable_email_block: boolean
          email_verification_required: boolean
          id: boolean
          login_cooldown_minutes: number
          login_ip_limit: number
          login_limit: number
          login_window_minutes: number
          registration_limit: number
          registration_window_minutes: number
          suspicious_detection: boolean
          updated_at: string
          updated_by: string | null
          verification_request_limit: number
        }
        SetofOptions: {
          from: "*"
          to: "security_settings"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      customer_staff_roles: {
        Args: Record<PropertyKey, never>
        Returns: Database["public"]["Enums"]["app_role"][]
      }
      deactivate_announcement: { Args: { _id: string }; Returns: undefined }
      email_domain: { Args: { address: string }; Returns: string }
      employment_blocks_staff: { Args: { _user_id: string }; Returns: boolean }
      ensure_designated_finance_admin: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      ensure_designated_super_admin: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      finalize_customer_account_deletion: {
        Args: { _customer_id: string }
        Returns: undefined
      }
      finance_account_activity: { Args: { _account_id: string }; Returns: Json }
      finance_account_balance: {
        Args: { _account_id: string }
        Returns: number
      }
      finance_approve_transaction: {
        Args: { _transaction_id: string }
        Returns: Json
      }
      finance_audit_log: { Args: { _limit?: number }; Returns: Json }
      finance_authorise_reversal: {
        Args: { _transaction_id: string }
        Returns: Json
      }
      finance_check_account_alerts: {
        Args: { _account_id: string }
        Returns: undefined
      }
      finance_complete_password_change: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      finance_confirm_transaction: {
        Args: { _bank_reference: string; _transaction_id: string }
        Returns: Json
      }
      finance_dashboard: { Args: Record<PropertyKey, never>; Returns: Json }
      finance_division_activity: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      finance_division_for_payment: {
        Args: { _payment_id: string }
        Returns: string
      }
      finance_has_bank_evidence: {
        Args: {
          _tx: Omit<
            Database["public"]["Tables"]["finance_transactions"]["Row"],
            Database["public"]["Tables"]["finance_transactions"]["ComputedFields"]
          >
        }
        Returns: boolean
      }
      finance_import_statement: {
        Args: { _account_id: string; _filename: string; _rows: Json }
        Returns: Json
      }
      finance_integration_status: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      finance_list_accounts: { Args: Record<PropertyKey, never>; Returns: Json }
      finance_list_transactions: {
        Args: { _account_id?: string; _status?: string }
        Returns: Json
      }
      finance_next_reference: {
        Args: Record<PropertyKey, never>
        Returns: string
      }
      finance_notify: {
        Args: {
          _description: string
          _priority?: string
          _reference: string
          _title: string
        }
        Returns: undefined
      }
      finance_period_summary: {
        Args: { _from: string; _to: string }
        Returns: Json
      }
      finance_portal_allowed: { Args: { _user_id: string }; Returns: boolean }
      begin_finance_password_claim: {
        Args: { _email: string; _ip: string }
        Returns: Json
      }
      complete_finance_password_claim: {
        Args: { _user_id: string }
        Returns: Json
      }
      finance_portal_state: { Args: Record<PropertyKey, never>; Returns: Json }
      finance_reconcile_payment: {
        Args: { _payment_id: string; _transaction_id: string }
        Returns: Json
      }
      finance_record_event: {
        Args: {
          _action: string
          _details?: Json
          _new: string
          _previous: string
          _tx: Omit<
            Database["public"]["Tables"]["finance_transactions"]["Row"],
            Database["public"]["Tables"]["finance_transactions"]["ComputedFields"]
          >
        }
        Returns: undefined
      }
      finance_record_transaction: {
        Args: {
          _account_id: string
          _amount: number
          _bank_reference: string
          _counterparty: string
          _description: string
          _direction: string
          _division: string
          _document_path: string
          _occurred_at: string
        }
        Returns: Json
      }
      finance_register_account: {
        Args: {
          _account_name: string
          _account_number: string
          _bank_name: string
          _branch: string
          _currency: string
          _low_balance_threshold: number
          _opening_balance: number
        }
        Returns: Json
      }
      finance_reject_transaction: {
        Args: { _reason: string; _transaction_id: string }
        Returns: Json
      }
      finance_report: {
        Args: { _from: string; _kind: string; _to: string }
        Returns: Json
      }
      finance_request_reversal: {
        Args: { _reason: string; _transaction_id: string }
        Returns: Json
      }
      finance_transaction_detail: {
        Args: { _transaction_id: string }
        Returns: Json
      }
      finance_transaction_json: {
        Args: {
          _row: Omit<
            Database["public"]["Tables"]["finance_transactions"]["Row"],
            Database["public"]["Tables"]["finance_transactions"]["ComputedFields"]
          >
        }
        Returns: Json
      }
      finance_unreconciled_payments: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      finance_write_audit: {
        Args: {
          _action: string
          _details?: Json
          _entity_id: string
          _entity_type: string
          _new: string
          _previous: string
          _reference: string
        }
        Returns: undefined
      }
      flag_security_event: {
        Args: {
          _account_id: string
          _details?: Json
          _email: string
          _event_type: string
          _ip: string
          _reason: string
        }
        Returns: string
      }
      get_security_settings: {
        Args: Record<PropertyKey, never>
        Returns: {
          admin_login_limit: number
          admin_mfa_required: boolean
          captcha_enabled: boolean
          disposable_email_block: boolean
          email_verification_required: boolean
          id: boolean
          login_cooldown_minutes: number
          login_ip_limit: number
          login_limit: number
          login_window_minutes: number
          registration_limit: number
          registration_window_minutes: number
          suspicious_detection: boolean
          updated_at: string
          updated_by: string | null
          verification_request_limit: number
        }
        SetofOptions: {
          from: "*"
          to: "security_settings"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      grant_designated_finance_admin: {
        Args: { _user_id: string }
        Returns: undefined
      }
      grant_designated_super_admin: {
        Args: { _user_id: string }
        Returns: undefined
      }
      has_any_role: {
        Args: {
          _roles: Database["public"]["Enums"]["app_role"][]
          _user_id: string
        }
        Returns: boolean
      }
      has_role: {
        Args: {
          _role: Database["public"]["Enums"]["app_role"]
          _user_id: string
        }
        Returns: boolean
      }
      is_apartment_available: {
        Args: {
          _apartment_id: string
          _end: string
          _exclude_service_id?: string
          _start: string
        }
        Returns: boolean
      }
      is_console_staff: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_customer_record: { Args: { _user_id: string }; Returns: boolean }
      is_disposable_email: { Args: { address: string }; Returns: boolean }
      is_finance_admin: { Args: { _user_id: string }; Returns: boolean }
      is_staff: { Args: { _user_id: string }; Returns: boolean }
      is_super_admin: { Args: { _user_id: string }; Returns: boolean }
      issue_registration_ticket: {
        Args: { _email: string; _ip: string }
        Returns: Json
      }
      list_customer_directory: {
        Args: Record<PropertyKey, never>
        Returns: {
          active_bookings: number
          booking_count: number
          completed_bookings: number
          created_at: string
          email: string
          full_name: string
          id: string
          latest_booking_at: string
          pending_bookings: number
          phone: string
          status: string
        }[]
      }
      list_security_events: {
        Args: Record<PropertyKey, never>
        Returns: {
          account_id: string
          created_at: string
          email: string
          event_type: string
          id: string
          ip_address: string
          reason: string
          status: string
        }[]
      }
      lookup_staff_email: { Args: { _email: string }; Returns: boolean }
      manage_employee_account: {
        Args: {
          _decision: string
          _department: Database["public"]["Enums"]["staff_department"]
          _reason: string
          _role: Database["public"]["Enums"]["app_role"]
          _user_id: string
        }
        Returns: Json
      }
      mask_account_number: {
        Args: { _account_number: string }
        Returns: string
      }
      note_auth_message_request: {
        Args: { _email: string; _ip: string; _kind: string }
        Returns: Json
      }
      note_customer_deletion_failure: {
        Args: { _customer_id: string; _reason: string }
        Returns: undefined
      }
      note_customer_profile_view: {
        Args: { _customer_id: string }
        Returns: undefined
      }
      note_login_attempt: {
        Args: {
          _email: string
          _ip: string
          _staff: boolean
          _success: boolean
        }
        Returns: Json
      }
      notify_event: {
        Args: {
          _action_url: string
          _category: string
          _created_by?: string
          _department?: Database["public"]["Enums"]["staff_department"]
          _description: string
          _essential?: boolean
          _event_key?: string
          _expires_at?: string
          _kind?: string
          _priority?: string
          _reference?: string
          _roles: Database["public"]["Enums"]["app_role"][]
          _title: string
          _user_ids: string[]
        }
        Returns: number
      }
      notify_roles: {
        Args: {
          _action_url: string
          _category: string
          _description: string
          _roles: Database["public"]["Enums"]["app_role"][]
          _title: string
        }
        Returns: undefined
      }
      notify_staff: {
        Args: {
          _action_url: string
          _category: string
          _description: string
          _title: string
        }
        Returns: undefined
      }
      prepare_customer_account_deletion: {
        Args: { _customer_id: string }
        Returns: Json
      }
      publish_announcement: {
        Args: {
          _all_approved?: boolean
          _department?: Database["public"]["Enums"]["staff_department"]
          _expires_at?: string
          _message: string
          _priority: string
          _roles?: Database["public"]["Enums"]["app_role"][]
          _title: string
        }
        Returns: string
      }
      quote_customer_booking: {
        Args: {
          _apartment_id?: string
          _end?: string
          _kind: string
          _start?: string
          _vehicle_id?: string
        }
        Returns: Json
      }
      record_report_export: {
        Args: {
          _category?: string
          _department?: string
          _format: string
          _from?: string
          _section: string
          _status?: string
          _to?: string
        }
        Returns: string
      }
      record_security_rejection: {
        Args: {
          _email: string
          _event_type: string
          _ip: string
          _reason: string
        }
        Returns: undefined
      }
      record_staff_action: {
        Args: {
          _action: string
          _details: Json
          _entity_id: string
          _entity_type: string
        }
        Returns: string
      }
      report_bookings: {
        Args: {
          _category: string
          _department: string
          _from: string
          _status: string
          _to: string
        }
        Returns: {
          created_at: string
          currency: string
          departments: string[]
          id: string
          kinds: string[]
          reference: string
          status: string
          total_amount: number
          user_id: string
        }[]
      }
      report_context: { Args: { _department: string }; Returns: Json }
      report_in_period: {
        Args: { _at: string; _from: string; _to: string }
        Returns: boolean
      }
      report_lusaka_day: { Args: { _at: string }; Returns: string }
      report_payments: {
        Args: { _category: string; _department: string; _status: string }
        Returns: {
          amount: number
          booking_id: string
          created_at: string
          currency: string
          id: string
          received_at: string
          reference: string
          reviewed_at: string
          status: string
          user_id: string
        }[]
      }
      report_service_department: { Args: { _kind: string }; Returns: string }
      report_status_applies: {
        Args: { _status: string; _values: string[] }
        Returns: boolean
      }
      report_support_category: { Args: { _category: string }; Returns: string }
      require_customer_manager: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      require_customer_reader: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      require_customer_target: {
        Args: { _customer_id: string }
        Returns: {
          avatar_url: string | null
          created_at: string
          email: string
          full_name: string | null
          id: string
          is_verified: boolean
          phone: string | null
          status: string
          updated_at: string
        }
        SetofOptions: {
          from: "*"
          to: "profiles"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      require_finance_portal: {
        Args: Record<PropertyKey, never>
        Returns: string
      }
      require_privileged_mfa: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      review_employee_application: {
        Args: {
          _decision: string
          _department: Database["public"]["Enums"]["staff_department"]
          _role: Database["public"]["Enums"]["app_role"]
          _user_id: string
        }
        Returns: {
          application_note: string | null
          created_at: string
          decision_reason: string | null
          department: Database["public"]["Enums"]["staff_department"] | null
          employee_ref: string
          employment_status: string
          job_title: string | null
          requested_role: Database["public"]["Enums"]["app_role"] | null
          reviewed_at: string | null
          reviewed_by: string | null
          staff_note: string | null
          updated_at: string
          user_id: string
        }
        SetofOptions: {
          from: "*"
          to: "employee_profiles"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      review_security_event: {
        Args: { _event_id: string; _status: string }
        Returns: undefined
      }
      role_is_active: {
        Args: {
          _roles: Database["public"]["Enums"]["app_role"][]
          _user_id: string
        }
        Returns: boolean
      }
      role_matches_department: {
        Args: {
          _department: Database["public"]["Enums"]["staff_department"]
          _role: Database["public"]["Enums"]["app_role"]
        }
        Returns: boolean
      }
      same_department: {
        Args: { _actor: string; _target: string }
        Returns: boolean
      }
      security_actor_is_privileged: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      set_airport_transfer_status: {
        Args: { _status: string; _transfer_id: string }
        Returns: Json
      }
      set_cargo_order_status: {
        Args: { _order_id: string; _status: string }
        Returns: Json
      }
      set_cargo_shipment_status: {
        Args: { _failure_reason: string; _shipment_id: string; _status: string }
        Returns: Json
      }
      set_customer_account_status: {
        Args: { _customer_id: string; _reason: string; _status: string }
        Returns: Json
      }
      set_employee_department: {
        Args: {
          _department: Database["public"]["Enums"]["staff_department"]
          _user_id: string
        }
        Returns: {
          application_note: string | null
          created_at: string
          decision_reason: string | null
          department: Database["public"]["Enums"]["staff_department"] | null
          employee_ref: string
          employment_status: string
          job_title: string | null
          requested_role: Database["public"]["Enums"]["app_role"] | null
          reviewed_at: string | null
          reviewed_by: string | null
          staff_note: string | null
          updated_at: string
          user_id: string
        }
        SetofOptions: {
          from: "*"
          to: "employee_profiles"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      set_notification_preference: {
        Args: { _category: string; _enabled: boolean }
        Returns: undefined
      }
      staff_in_departments: {
        Args: {
          _departments: Database["public"]["Enums"]["staff_department"][]
        }
        Returns: boolean
      }
      submit_customer_booking: {
        Args: {
          _airline?: string
          _airport?: string
          _apartment_id?: string
          _destination?: string
          _end?: string
          _flight_number?: string
          _guests?: number
          _kind: string
          _notes?: string
          _passengers?: number
          _pickup?: string
          _start?: string
          _vehicle_id?: string
        }
        Returns: Json
      }
      submit_employee_application: {
        Args: {
          _department: Database["public"]["Enums"]["staff_department"]
          _note: string
          _requested_role: Database["public"]["Enums"]["app_role"]
        }
        Returns: {
          application_note: string | null
          created_at: string
          decision_reason: string | null
          department: Database["public"]["Enums"]["staff_department"] | null
          employee_ref: string
          employment_status: string
          job_title: string | null
          requested_role: Database["public"]["Enums"]["app_role"] | null
          reviewed_at: string | null
          reviewed_by: string | null
          staff_note: string | null
          updated_at: string
          user_id: string
        }
        SetofOptions: {
          from: "*"
          to: "employee_profiles"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      support_can_handle: { Args: Record<PropertyKey, never>; Returns: boolean }
      support_transition_allowed: {
        Args: { _from: string; _to: string }
        Returns: boolean
      }
      touch_rate_bucket: {
        Args: {
          _cooldown_minutes: number
          _key: string
          _limit: number
          _window_minutes: number
        }
        Returns: Json
      }
      transfer_actor_allowed: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      transfer_status_change_allowed: {
        Args: {
          _from: string
          _stage: Database["public"]["Enums"]["transfer_stage"]
          _to: string
        }
        Returns: boolean
      }
      update_airport_transfer: {
        Args: {
          _airport: string
          _arrival: string
          _destination: string
          _emergency_contact: string
          _flight_number: string
          _passengers: number
          _pickup: string
          _transfer_id: string
        }
        Returns: Json
      }
      update_cargo_movement: {
        Args: {
          _collected_at: string
          _delivered_at: string
          _delivery_notes: string
          _failure_reason: string
          _shipment_id: string
        }
        Returns: Json
      }
      update_cargo_order: {
        Args: {
          _category: string
          _collection_address: string
          _collection_at: string
          _collection_contact: string
          _collection_phone: string
          _delivery_address: string
          _delivery_contact: string
          _delivery_due: string
          _delivery_phone: string
          _description: string
          _estimated_amount: number
          _handling: string
          _height_cm: number
          _length_cm: number
          _order_id: string
          _packages: number
          _weight: number
          _width_cm: number
        }
        Returns: Json
      }
      update_customer_profile: {
        Args: { _customer_id: string; _full_name: string; _phone: string }
        Returns: Json
      }
      update_department_summary: {
        Args: {
          _department: Database["public"]["Enums"]["staff_department"]
          _summary: string
        }
        Returns: Json
      }
      update_employee_details: {
        Args: { _job_title: string; _staff_note: string; _user_id: string }
        Returns: Json
      }
      update_security_settings: {
        Args: { _settings: Json }
        Returns: {
          admin_login_limit: number
          admin_mfa_required: boolean
          captcha_enabled: boolean
          disposable_email_block: boolean
          email_verification_required: boolean
          id: boolean
          login_cooldown_minutes: number
          login_ip_limit: number
          login_limit: number
          login_window_minutes: number
          registration_limit: number
          registration_window_minutes: number
          suspicious_detection: boolean
          updated_at: string
          updated_by: string | null
          verification_request_limit: number
        }
        SetofOptions: {
          from: "*"
          to: "security_settings"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      update_support_ticket: {
        Args: {
          _assignee: string
          _category: string
          _conversation_id: string
          _department: Database["public"]["Enums"]["staff_department"]
          _due_at: string
          _priority: string
          _resolution: string
          _status: string
        }
        Returns: Json
      }
      vehicle_has_conflict: {
        Args: {
          _booking_id: string
          _end: string
          _exclude_service_id: string
          _exclude_transfer_id: string
          _start: string
          _vehicle_id: string
        }
        Returns: boolean
      }
      vehicle_image_visible: { Args: { _vehicle_id: string }; Returns: boolean }
      write_security_audit: {
        Args: {
          _action: string
          _actor_email: string
          _actor_id: string
          _details: Json
          _entity_id: string
          _entity_type: string
          _ip: string
        }
        Returns: undefined
      }
    }
    Enums: {
      app_role:
        | "super_admin"
        | "admin"
        | "manager"
        | "driver"
        | "housekeeping"
        | "support"
        | "finance"
        | "operations"
        | "customer"
        | "finance_admin"
      booking_stage:
        | "submitted"
        | "approved"
        | "payment_verified"
        | "driver_assigned"
        | "apartment_ready"
        | "arrival"
        | "completed"
      booking_status:
        | "pending"
        | "approved"
        | "in_progress"
        | "completed"
        | "cancelled"
      document_category:
        | "passport"
        | "national_id"
        | "drivers_licence"
        | "invoice"
        | "receipt"
        | "contract"
        | "rental_agreement"
        | "other"
      maintenance_status:
        | "scheduled"
        | "in_progress"
        | "completed"
        | "cancelled"
      payment_status:
        | "pending"
        | "under_review"
        | "approved"
        | "rejected"
        | "refunded"
      request_status: "new" | "in_review" | "approved" | "rejected" | "closed"
      request_type:
        | "enquiry"
        | "support"
        | "cargo"
        | "get_cash"
        | "construction"
        | "real_estate"
        | "tour"
        | "other"
      service_kind:
        | "apartment"
        | "vehicle"
        | "airport_transfer"
        | "tour"
        | "cargo"
        | "logistics"
        | "get_cash"
        | "construction"
        | "property"
      staff_department:
        | "administration"
        | "finance"
        | "operations"
        | "support"
        | "housekeeping"
      transfer_stage:
        | "flight_scheduled"
        | "driver_assigned"
        | "driver_en_route"
        | "driver_waiting"
        | "picked_up"
        | "completed"
      vehicle_status:
        | "available"
        | "reserved"
        | "assigned"
        | "in_use"
        | "maintenance"
        | "unavailable"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      app_role: [
        "super_admin",
        "admin",
        "manager",
        "driver",
        "housekeeping",
        "support",
        "finance",
        "operations",
        "customer",
        "finance_admin",
      ],
      booking_stage: [
        "submitted",
        "approved",
        "payment_verified",
        "driver_assigned",
        "apartment_ready",
        "arrival",
        "completed",
      ],
      booking_status: [
        "pending",
        "approved",
        "in_progress",
        "completed",
        "cancelled",
      ],
      document_category: [
        "passport",
        "national_id",
        "drivers_licence",
        "invoice",
        "receipt",
        "contract",
        "rental_agreement",
        "other",
      ],
      maintenance_status: [
        "scheduled",
        "in_progress",
        "completed",
        "cancelled",
      ],
      payment_status: [
        "pending",
        "under_review",
        "approved",
        "rejected",
        "refunded",
      ],
      request_status: ["new", "in_review", "approved", "rejected", "closed"],
      request_type: [
        "enquiry",
        "support",
        "cargo",
        "get_cash",
        "construction",
        "real_estate",
        "tour",
        "other",
      ],
      service_kind: [
        "apartment",
        "vehicle",
        "airport_transfer",
        "tour",
        "cargo",
        "logistics",
        "get_cash",
        "construction",
        "property",
      ],
      staff_department: [
        "administration",
        "finance",
        "operations",
        "support",
        "housekeeping",
      ],
      transfer_stage: [
        "flight_scheduled",
        "driver_assigned",
        "driver_en_route",
        "driver_waiting",
        "picked_up",
        "completed",
      ],
      vehicle_status: [
        "available",
        "reserved",
        "assigned",
        "in_use",
        "maintenance",
        "unavailable",
      ],
    },
  },
} as const
