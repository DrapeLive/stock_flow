"use client";

import { useId } from "react";
import {
  customerRegistrationTypes, customerStates, gstinIsOptional,
  type CustomerGstFields,
} from "@/lib/customerGst";

export default function CustomerGstDetails({ value, onChange, errors, readOnly = false }: {
  value: CustomerGstFields;
  onChange: (value: CustomerGstFields) => void;
  errors: Record<string, string>;
  readOnly?: boolean;
}) {
  const id = useId();
  const control = "w-full bg-white border border-gray-100 rounded-xl h-12 px-3 disabled:bg-gray-100 disabled:text-gray-600";
  const label = "block text-xs font-bold uppercase tracking-widest text-gray-500 mb-1.5";
  const optional = gstinIsOptional(value.gst_registration_type);
  return <div className="space-y-4">
    {readOnly && <p className="text-sm text-gray-600">GST details are managed in Tally. Update the ledger there and sync the changes.</p>}
    <div>
      <label className={label} htmlFor={`${id}-registration`}>GST registration type</label>
      <select id={`${id}-registration`} className={control} disabled={readOnly}
        value={value.gst_registration_type}
        onChange={(event) => onChange({ ...value, gst_registration_type: event.target.value })}
        aria-invalid={Boolean(errors.gst_registration_type)}>
        <option value="">Select registration type</option>
        {value.gst_registration_type && !customerRegistrationTypes.some((row) => row.value === value.gst_registration_type)
          && <option value={value.gst_registration_type}>{value.gst_registration_type}</option>}
        {customerRegistrationTypes.map((row) => <option key={row.value} value={row.value}>{row.label}</option>)}
      </select>
      {errors.gst_registration_type && <p role="alert" className="text-sm text-red-600">{errors.gst_registration_type}</p>}
    </div>
    <div>
      <label className={label} htmlFor={`${id}-gst`}>GSTIN{optional ? " (optional)" : ""}</label>
      <input id={`${id}-gst`} className={control} disabled={readOnly}
        value={value.gst} placeholder={optional ? "Leave blank if the customer has no GSTIN" : "e.g. 29ABCDE1234F1Z5"}
        onChange={(event) => onChange({ ...value, gst: event.target.value.toUpperCase() })}
        aria-invalid={Boolean(errors.gst)} />
      {optional && <p className="mt-1 text-xs text-gray-500">Applicable GST can still be charged according to the invoice's tax treatment.</p>}
      {errors.gst && <p role="alert" className="text-sm text-red-600">{errors.gst}</p>}
    </div>
    <div>
      <label className={label} htmlFor={`${id}-state`}>Customer state</label>
      <select id={`${id}-state`} className={control} disabled={readOnly}
        value={value.state_code}
        onChange={(event) => {
          const state = customerStates.find((row) => row.code === event.target.value);
          onChange({ ...value, state_code: state?.code ?? "", state: state?.name ?? "" });
        }} aria-invalid={Boolean(errors.state_code)}>
        <option value="">Select state</option>
        {value.state_code && !customerStates.some((row) => row.code === value.state_code)
          && <option value={value.state_code}>{value.state || value.state_code}</option>}
        {customerStates.map((row) => <option key={row.code} value={row.code}>{row.name}</option>)}
      </select>
      {errors.state_code && <p role="alert" className="text-sm text-red-600">{errors.state_code}</p>}
    </div>
  </div>;
}
