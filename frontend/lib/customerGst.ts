import type { Customer } from "@/types/customer";

export interface CustomerGstFields {
  gst: string;
  gst_registration_type: string;
  state: string;
  state_code: string;
}

// Keep these names/codes aligned with backend/apps/tally/gst.py.
export const customerStates = [
  { code: "01", name: "Jammu and Kashmir" },
  { code: "02", name: "Himachal Pradesh" },
  { code: "03", name: "Punjab" },
  { code: "04", name: "Chandigarh" },
  { code: "05", name: "Uttarakhand" },
  { code: "06", name: "Haryana" },
  { code: "07", name: "Delhi" },
  { code: "08", name: "Rajasthan" },
  { code: "09", name: "Uttar Pradesh" },
  { code: "10", name: "Bihar" },
  { code: "11", name: "Sikkim" },
  { code: "12", name: "Arunachal Pradesh" },
  { code: "13", name: "Nagaland" },
  { code: "14", name: "Manipur" },
  { code: "15", name: "Mizoram" },
  { code: "16", name: "Tripura" },
  { code: "17", name: "Meghalaya" },
  { code: "18", name: "Assam" },
  { code: "19", name: "West Bengal" },
  { code: "20", name: "Jharkhand" },
  { code: "21", name: "Odisha" },
  { code: "22", name: "Chhattisgarh" },
  { code: "23", name: "Madhya Pradesh" },
  { code: "24", name: "Gujarat" },
  { code: "26", name: "Dadra and Nagar Haveli and Daman and Diu" },
  { code: "27", name: "Maharashtra" },
  { code: "29", name: "Karnataka" },
  { code: "30", name: "Goa" },
  { code: "31", name: "Lakshadweep" },
  { code: "32", name: "Kerala" },
  { code: "33", name: "Tamil Nadu" },
  { code: "34", name: "Puducherry" },
  { code: "35", name: "Andaman and Nicobar Islands" },
  { code: "36", name: "Telangana" },
  { code: "37", name: "Andhra Pradesh" },
  { code: "38", name: "Ladakh" },
];

export const customerRegistrationTypes = [
  { value: "REGULAR", label: "Regular" },
  { value: "COMPOSITION", label: "Composition" },
  { value: "UNREGISTERED", label: "Unregistered" },
  { value: "CONSUMER", label: "Consumer" },
  { value: "COMPOSITION_UNREGISTERED", label: "Composition (unregistered)" },
  { value: "OTHER", label: "Other" },
];

export function gstinIsOptional(registrationType: string): boolean {
  return ["UNREGISTERED", "CONSUMER", "COMPOSITION_UNREGISTERED"].includes(registrationType);
}

export function customerGstFields(customer?: Partial<CustomerGstFields>): CustomerGstFields {
  return {
    gst: customer?.gst ?? "",
    gst_registration_type: customer?.gst_registration_type ?? "",
    state: customer?.state ?? "",
    state_code: customer?.state_code ?? "",
  };
}

export function customerGstIsReadOnly(customer: Customer | null): boolean {
  return Boolean(customer?.tally_ledger && (customer.source === "TALLY" || customer.tally_synced_at));
}

export function customerGstPayload(fields: CustomerGstFields): CustomerGstFields {
  return {
    gst: fields.gst.trim().toUpperCase(),
    gst_registration_type: fields.gst_registration_type,
    state: fields.state,
    state_code: fields.state_code,
  };
}

export function validateCustomerGst(fields: CustomerGstFields): Record<string, string> {
  const errors: Record<string, string> = {};
  const gstin = fields.gst.trim().toUpperCase();
  if (!customerRegistrationTypes.some((type) => type.value === fields.gst_registration_type)) {
    errors.gst_registration_type = "Choose the customer's GST registration type";
  }
  if (!gstin && !gstinIsOptional(fields.gst_registration_type)) {
    errors.gst = "Enter GSTIN for a registered customer, or select Unregistered or Consumer";
  } else if (gstin && !/^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(gstin)) {
    errors.gst = "Invalid GST format (e.g. 29ABCDE1234F1Z5)";
  }
  const state = customerStates.find((row) => row.code === fields.state_code);
  if (!state || state.name !== fields.state) {
    errors.state_code = "Choose the customer's state";
  } else if (gstin && !errors.gst && gstin.slice(0, 2) !== state.code) {
    errors.gst = "GSTIN state must match the customer's state";
  }
  return errors;
}
